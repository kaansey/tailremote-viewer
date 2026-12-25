// SPDX-License-Identifier: AGPL-3.0
// TailRemote v2.4.0 upload protocol: web/transfer-queue.js,
// linux/src/host/tr_host_transfer.c. Explicit file chooser only.
import AppKit
import Darwin

struct TransferEntry: Sendable {
    let source: URL
    let parts: [String]
    let directory: Bool
    let bytes: Int64
    let device: Int32
    let inode: UInt64
    let modifiedSeconds: Int
    let modifiedNanos: Int
    var name: String { parts.last! }
    var relativePath: String { parts.joined(separator:"/") }
    func matches(_ s:stat) -> Bool {
        (s.st_mode & S_IFMT) == (directory ? S_IFDIR : S_IFREG) &&
        s.st_dev == device && s.st_ino == inode &&
        (directory || s.st_size == bytes) &&
        s.st_mtimespec.tv_sec == modifiedSeconds && s.st_mtimespec.tv_nsec == modifiedNanos
    }
}
enum TransferDestination:String, Sendable {
    case downloads, desktop
    var label:String { self == .downloads ? "Downloads" : "Desktop" }
}

struct TransferPlan: Sendable {
    let entries:[TransferEntry]
    let bytes:Int64
    let skipped:Int
    let group:String?
    var fileCount:Int { entries.filter { !$0.directory }.count }
    var folderCount:Int { entries.count - fileCount }
    var rootDescription:String { group ?? entries.first!.name }

    static func safeName(_ name:String) -> Bool {
        guard !name.isEmpty, name != ".", name != "..", name.utf8.count <= 200,
              name == name.trimmingCharacters(in:.whitespacesAndNewlines),
              !name.hasSuffix(".") else { return false }
        let forbidden = CharacterSet(charactersIn:"/\\:%*?\"<>|").union(.controlCharacters)
            .union(CharacterSet(charactersIn:"\u{061C}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"))
        guard name.rangeOfCharacter(from:forbidden) == nil else { return false }
        let stem = name.split(separator:".",omittingEmptySubsequences:false).first?.uppercased() ?? ""
        return !["CON","PRN","AUX","NUL","COM1","COM2","COM3","COM4","COM5","COM6","COM7","COM8","COM9","LPT1","LPT2","LPT3","LPT4","LPT5","LPT6","LPT7","LPT8","LPT9"].contains(stem)
    }
    static func localStat(_ url:URL) throws -> stat {
        var info = stat()
        guard lstat(url.path,&info) == 0 else { throw ViewerError("A selected item is unreadable or has moved.") }
        return info
    }
    static func build(_ urls:[URL]) throws -> TransferPlan {
        guard !urls.isEmpty, urls.count <= 10000 else { throw ViewerError("Choose between 1 and 10,000 items.") }
        let selected = try urls.map { url -> (URL,stat) in
            guard url.isFileURL, !url.lastPathComponent.hasPrefix("."), safeName(url.lastPathComponent) else {
                throw ViewerError("Hidden top-level items or unsupported file names cannot be transferred.")
            }
            return (url,try localStat(url))
        }
        let grouped = selected.count > 1 || (selected[0].1.st_mode & S_IFMT) == S_IFDIR
        // Every grouped transfer has a fresh top-level folder to avoid merging
        // with an existing user folder or a previously cancelled transfer.
        let group = grouped ? "TailRemote-" + UUID().uuidString.lowercased() : nil
        var entries:[TransferEntry] = [], bytes:Int64 = 0, skipped = 0
        var seen = Set<String>()
        func add(_ url:URL, parts:[String], selected:Bool) throws {
            try Task.checkCancellation()
            guard parts.count <= 32, parts.joined(separator:"/").utf8.count <= 900,
                  entries.count < 10000 else { throw ViewerError("Folder is too deep, paths too long, or more than 10,000 entries.") }
            let s = try localStat(url), kind = s.st_mode & S_IFMT
            if !selected && (url.lastPathComponent.hasPrefix(".") || kind == S_IFLNK) { skipped += 1; return }
            guard kind == S_IFDIR || kind == S_IFREG else {
                if !selected { skipped += 1; return }
                throw ViewerError("Choose regular files or folders, not aliases to folders, symbolic links or devices.")
            }
            guard safeName(parts.last!) else { throw ViewerError("A selected name is not portable across remote platforms: " + parts.last!) }
            let key = parts.joined(separator:"/").precomposedStringWithCanonicalMapping.lowercased()
            guard seen.insert(key).inserted else { throw ViewerError("Selected items contain colliding names. Please rename or send separately.") }
            let size = kind == S_IFDIR ? Int64(0) : s.st_size
            let (total,overflow) = bytes.addingReportingOverflow(size)
            guard size >= 0, !overflow else { throw ViewerError("Invalid transfer size.") }
            bytes = total
            let entry = TransferEntry(source:url,parts:parts,directory:kind == S_IFDIR,bytes:size,device:s.st_dev,
                inode:s.st_ino,modifiedSeconds:s.st_mtimespec.tv_sec,modifiedNanos:s.st_mtimespec.tv_nsec)
            entries.append(entry)
            if entry.directory {
                let children = try FileManager.default.contentsOfDirectory(at:url,includingPropertiesForKeys:nil)
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                guard entry.matches(try localStat(url)) else { throw ViewerError("The chosen folder changed during selection. Try again.") }
                for child in children {
                    try add(child,parts:parts + [child.lastPathComponent],selected:false)
                }
                guard entry.matches(try localStat(url)) else { throw ViewerError("The chosen folder changed during selection. Try again.") }
            }
        }
        for (url,_) in selected {
            try add(url,parts:(group.map { [$0] } ?? []) + [url.lastPathComponent],selected:true)
        }
        return TransferPlan(entries:entries,bytes:bytes,skipped:skipped,group:group)
    }
}

// Read only approved regular files. Open without following a final symlink,
// check the approved identity, and create a private immutable upload snapshot
// in a scratch directory. Streams in chunks rather than loading into memory.
func snapshot(_ entry:TransferEntry, to scratch:URL) throws -> URL {
    guard !entry.directory else { throw ViewerError("Cannot read a directory as a file.") }
    let input = open(entry.source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard input >= 0 else { throw ViewerError("Could not read the selected file. It may have changed.") }
    defer { Darwin.close(input) }
    var info = stat()
    guard fstat(input,&info) == 0, entry.matches(info) else {
        throw ViewerError("Selected file changed after confirmation. Choose it again.")
    }
    let out = scratch.appendingPathComponent(UUID().uuidString)
    let fd = open(out.path,O_WRONLY | O_CREAT | O_EXCL,0o600)
    guard fd >= 0 else { throw ViewerError("Cannot create a temporary upload copy.") }
    defer { Darwin.close(fd) }
    let memory = UnsafeMutablePointer<UInt8>.allocate(capacity: 512 * 1024)
    defer { memory.deallocate() }
    var total:Int64 = 0
    while true {
        try Task.checkCancellation()
        let count = Darwin.read(input,memory,512 * 1024)
        if count == 0 { break }
        if count < 0 {
            if errno == EINTR { continue }
            throw ViewerError("Reading the selected file failed.")
        }
        total += Int64(count)
        guard total <= entry.bytes else { throw ViewerError("Selected file changed during preparation.") }
        var written = 0
        while written < count {
            let n = Darwin.write(fd,memory.advanced(by:written),count-written)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw ViewerError("Preparing the file failed. Check free disk space.") }
            written += n
        }
    }
    guard total == entry.bytes, fstat(input,&info) == 0, entry.matches(info) else {
        throw ViewerError("Selected file changed during preparation.")
    }
    return out
}

final class UploadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let callback: @Sendable (Int64)->Void
    init(_ callback:@escaping @Sendable (Int64)->Void) { self.callback = callback }
    func urlSession(_ session:URLSession, task:URLSessionTask, didSendBodyData bytesSent:Int64,totalBytesSent:Int64,totalBytesExpectedToSend:Int64) {
        callback(totalBytesSent)
    }
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
}

final class TransferClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let device:Device
    private let configuration:URLSessionConfiguration
    init(_ device:Device, configuration:URLSessionConfiguration = .ephemeral) {
        self.device = device
        self.configuration = configuration
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 3600
    }
    private lazy var client = URLSession(configuration:configuration,delegate:self,delegateQueue:nil)
    func close() { client.invalidateAndCancel() }
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
    static func encodeHeader(_ value:String) -> String {
        value.addingPercentEncoding(withAllowedCharacters:CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"))!
    }
    static func request(device:Device, entry:TransferEntry, destination:TransferDestination, grouped:Bool) throws -> URLRequest {
        let origin = try device.normalized().origin
        var req = URLRequest(url:URL(string:origin + "/api/files/upload")!)
        req.httpMethod = "POST"
        req.setValue(origin,forHTTPHeaderField:"Origin")
        req.setValue(encodeHeader(entry.name),forHTTPHeaderField:"X-Filename")
        req.setValue(destination.rawValue,forHTTPHeaderField:"X-Destination")
        req.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
        req.setValue(String(entry.bytes),forHTTPHeaderField:"Content-Length")
        if entry.directory { req.setValue("directory",forHTTPHeaderField:"X-Entry-Type") }
        if grouped { req.setValue(encodeHeader(entry.relativePath),forHTTPHeaderField:"X-Relative-Path") }
        return req
    }
    // This host accepts normal HTTPS uploads; no host filesystem paths or
    // remote clipboard operations are sent. Validate acknowledgment strictly.
    static func receipt(_ data:Data, _ response:URLResponse, entry:TransferEntry, destination:TransferDestination) throws -> String {
        guard let http = response as? HTTPURLResponse else { throw ViewerError("Invalid host response.") }
        guard (200...299).contains(http.statusCode) else {
            throw ViewerError("Upload failed (HTTP \(http.statusCode)). No further files sent.")
        }
        guard data.count <= 65536, let json = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              json["destination"] as? String == destination.rawValue,
              let name = json["name"] as? String, TransferPlan.safeName(name),
              let size = json["size"] as? NSNumber, size.int64Value == entry.bytes else {
            throw ViewerError("Host did not acknowledge the expected transfer. Check the destination before retrying.")
        }
        return name
    }
    func upload(_ entry:TransferEntry, file:URL?, destination:TransferDestination, grouped:Bool,
                progress:@escaping @Sendable (Int64)->Void) async throws -> String {
        let req = try Self.request(device:device,entry:entry,destination:destination,grouped:grouped)
        let delegate = UploadProgress(progress)
        let reply:(Data,URLResponse)
        if entry.directory { reply = try await client.upload(for:req,from:Data(),delegate:delegate) }
        else {
            guard let file else { throw ViewerError("No upload file prepared.") }
            reply = try await client.upload(for:req,fromFile:file,delegate:delegate)
        }
        try Task.checkCancellation()
        return try Self.receipt(reply.0,reply.1,entry:entry,destination:destination)
    }
}

@MainActor final class TransferProgressWindow: NSObject {
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:440,height:165),styleMask:[.titled],backing:.buffered,defer:false)
    let headline = NSTextField(labelWithString:"Preparing selected items…")
    let detail = NSTextField(wrappingLabelWithString:"Nothing is sent until you confirm.")
    let indicator = NSProgressIndicator(frame:.zero)
    let cancel = NSButton(title:"Cancel",target:nil,action:nil)
    var onCancel:(() -> Void)?
    override init() {
        super.init()
        window.title = "File transfer"
        window.isReleasedWhenClosed = false
        headline.font = .systemFont(ofSize:14,weight:.semibold)
        headline.lineBreakMode = .byTruncatingMiddle
        indicator.style = .bar
        indicator.isIndeterminate = true
        indicator.startAnimation(nil)
        cancel.target = self; cancel.action = #selector(cancelPressed); cancel.keyEquivalent = "\u{1b}"
        let stack = NSStackView(views:[headline,detail,indicator,cancel])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let view = window.contentView!
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:20),
            stack.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-20),
            stack.topAnchor.constraint(equalTo:view.topAnchor,constant:20),
            detail.widthAnchor.constraint(equalTo:stack.widthAnchor),
            headline.widthAnchor.constraint(equalTo:stack.widthAnchor),
            indicator.widthAnchor.constraint(equalTo:stack.widthAnchor)
        ])
    }
    @objc func cancelPressed() {
        cancel.isEnabled = false
        headline.stringValue = "Cancelling…"
        indicator.isIndeterminate = true
        indicator.startAnimation(nil)
        onCancel?()
    }
    func update(_ text:String, _ subtitle:String, ratio:Double?) {
        guard cancel.isEnabled else { return }
        headline.stringValue = text; detail.stringValue = subtitle
        if let ratio {
            indicator.stopAnimation(nil)
            indicator.isIndeterminate = false
            indicator.minValue = 0; indicator.maxValue = 1
            indicator.doubleValue = max(0,min(1,ratio))
        } else {
            indicator.isIndeterminate = true; indicator.startAnimation(nil)
        }
    }
}

extension App {
    var canTransfer:Bool { !smoke && readySent && peer?.ready == true && transferTask == nil && win.attachedSheet == nil }
    @objc func chooseTransfer() {
        guard canTransfer, let r = peer else { return }
        // File chooser and transfers do not inherit remote keyboard capture.
        disarm()
        let panel = NSOpenPanel()
        panel.title = "Send Files or Folders"
        panel.message = "Select only the items you want to send to " + r.device.name + "."
        panel.prompt = "Review Transfer"
        panel.canChooseFiles = true; panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true; panel.resolvesAliases = false
        panel.canCreateDirectories = false; panel.showsHiddenFiles = false
        let destination = NSPopUpButton(frame:NSRect(x:0,y:0,width:200,height:28))
        destination.addItems(withTitles:["Remote Downloads","Remote Desktop"])
        let accessory = NSStackView(views:[NSTextField(labelWithString:"Destination:"),destination])
        accessory.spacing = 8; accessory.orientation = .horizontal
        panel.accessoryView = accessory
        panel.beginSheetModal(for:win) { [weak self,weak r] result in
            guard let self, let r, self.peer === r, result == .OK else { return }
            let dest:TransferDestination = destination.indexOfSelectedItem == 1 ? .desktop : .downloads
            self.prepareTransfer(panel.urls, to:r, destination:dest)
        }
    }
    func showTransferProgress() -> TransferProgressWindow {
        let progress = TransferProgressWindow()
        progress.onCancel = { [weak self] in self?.transferTask?.cancel() }
        transferProgress = progress
        win.beginSheet(progress.window)
        return progress
    }
    func closeTransferProgress() {
        if let progress = transferProgress {
            if progress.window.sheetParent === win { win.endSheet(progress.window) }
            progress.window.orderOut(nil)
        }
        transferProgress = nil
    }
    func cancelTransferOnDisconnect() {
        transferTask?.cancel()
        if let sheet = transferConfirmation, sheet.sheetParent === win {
            win.endSheet(sheet,returnCode:.alertSecondButtonReturn)
        }
    }
    func prepareTransfer(_ urls:[URL], to r:Receiver, destination:TransferDestination) {
        guard transferTask == nil, peer === r else { return }
        _ = showTransferProgress()
        transferTask = Task { [weak self,weak r] in
            guard let self, let r else { return }
            do {
                let work = Task.detached(priority:.userInitiated) { try TransferPlan.build(urls) }
                let plan = try await withTaskCancellationHandler(operation:{ try await work.value },onCancel:{ work.cancel() })
                try Task.checkCancellation()
                self.closeTransferProgress()
                guard self.peer === r, r.ready else { throw CancellationError() }
                let alert = NSAlert()
                alert.messageText = "Send to " + r.device.name + "?"
                let amount = ByteCountFormatter.string(fromByteCount:plan.bytes,countStyle:.file)
                let location = destination.label + (plan.group.map{"/" + $0} ?? "")
                alert.informativeText = "\(plan.fileCount) file(s), \(plan.folderCount) folder(s) · \(amount)\n\nRemote destination: \(location)\nHost: \(r.device.origin)\n\n\(plan.skipped == 0 ? "" : "\(plan.skipped) hidden item(s), link(s), or special entries excluded.\n")Existing files are not overwritten. If cancelled, files already sent remain on the host. A temporary copy of each file is removed after sending."
                alert.addButton(withTitle:"Send")
                alert.addButton(withTitle:"Cancel")
                self.transferConfirmation = alert.window
                let choice = await alert.beginSheetModal(for:self.win)
                self.transferConfirmation = nil
                try Task.checkCancellation()
                guard choice == .alertFirstButtonReturn, self.peer === r, r.ready else { throw CancellationError() }
                await self.runTransfer(plan,to:r,destination:destination)
            } catch {
                self.closeTransferProgress()
                if !(error is CancellationError), !Task.isCancelled {
                    self.transferNotice("Unable to prepare transfer", error.localizedDescription)
                }
            }
            self.transferTask = nil
            self.refreshTransferButton()
        }
        refreshTransferButton()
    }
    func runTransfer(_ plan:TransferPlan,to r:Receiver,destination:TransferDestination) async {
        let progress = showTransferProgress()
        let client = TransferClient(r.device)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("TailRemoteUpload-" + UUID().uuidString)
        var completed = 0, bytes:Int64 = 0, lastName = "", outcome = ""
        var created = false
        do {
            try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            created = true
            for entry in plan.entries {
                try Task.checkCancellation()
                guard peer === r, r.ready else { throw CancellationError() }
                progress.update("Preparing " + entry.name,"\(completed) of \(plan.entries.count) items sent",ratio:nil)
                let body:URL?
                if entry.directory {
                    guard entry.matches(try TransferPlan.localStat(entry.source)) else { throw ViewerError("A source folder changed. Please select it again.") }
                    body = nil
                } else {
                    let work = Task.detached(priority:.utility) { try snapshot(entry,to:temp) }
                    body = try await withTaskCancellationHandler(operation:{ try await work.value },onCancel:{ work.cancel() })
                }
                try Task.checkCancellation()
                guard peer === r, r.ready else { throw CancellationError() }
                let completedBytes = bytes, count = completed, total = max(1,plan.bytes)
                let header = "Sending " + entry.name
                progress.update(header,"\(count) of \(plan.entries.count) items sent",ratio:Double(completedBytes)/Double(total))
                lastName = try await client.upload(entry,file:body,destination:destination,grouped:plan.group != nil) { sent in
                    let transferred = completedBytes + max(0,min(sent,entry.bytes))
                    Task { @MainActor in
                        guard self.transferProgress === progress else { return }
                        progress.update(header, ByteCountFormatter.string(fromByteCount:transferred,countStyle:.file) + " of " + ByteCountFormatter.string(fromByteCount:plan.bytes,countStyle:.file),ratio:Double(transferred)/Double(total))
                    }
                }
                completed += 1; bytes += entry.bytes
                if let body { try? FileManager.default.removeItem(at:body) }
            }
            let location = destination.label + "/" + (plan.group ?? lastName)
            outcome = "\(completed) item(s) acknowledged by the host.\nRemote location: \(location)"
        } catch {
            if Task.isCancelled || error is CancellationError {
                outcome = "Cancelled. \(completed) item(s) acknowledged; the item in flight may have finished. Check the remote destination."
            } else {
                outcome = "\(error.localizedDescription)\n\(completed) item(s) acknowledged. Check the remote destination for partial results."
            }
        }
        client.close()
        if created { try? FileManager.default.removeItem(at:temp) }
        closeTransferProgress()
        if !terminating { transferNotice(completed == plan.entries.count ? "Transfer complete" : "Transfer stopped",outcome) }
    }
    func transferNotice(_ title:String,_ message:String) {
        guard win.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = message
        alert.beginSheetModal(for:win) { [weak self] _ in self?.refreshTransferButton() }
    }
    func refreshTransferButton() {
        files.isEnabled = canTransfer
        files.title = transferTask == nil ? "Files…" : "Transfer…"
    }
}
