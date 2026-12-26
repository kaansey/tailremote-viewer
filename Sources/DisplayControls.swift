// SPDX-License-Identifier: AGPL-3.0
// Capability policy for TailRemote v2.4.0, not the operating system of this viewer.
import AppKit

enum DisplayChoice: Equatable {
    case select(String), scale(String,Int), add, remove(String)
}

struct DisplayRow {
    let display: RemoteDisplay
    let id:String, name:String, width:Int, height:Int, pixelWidth:Int, isVirtual:Bool, modes:[[Int]]
    init?(_ raw:[String:Any]) {
        guard let id = raw["id"] as? String, !id.isEmpty, id.utf8.count <= 256,
              id != ".", id != "..", id.rangeOfCharacter(from:.controlCharacters) == nil,
              !id.contains("/"), !id.contains("%"), !id.contains("?"), !id.contains("#") else { return nil }
        guard let display = RemoteDisplay(raw) else { return nil }
        self.display = display
        self.id = id
        name = String((raw["name"] as? String ?? id).prefix(100))
        width = raw["width"] as? Int ?? 0; height = raw["height"] as? Int ?? 0
        pixelWidth = raw["pixelWidth"] as? Int ?? width
        isVirtual = raw["isVirtual"] as? Bool == true
        modes = raw["modes"] as? [[Int]] ?? []
    }
    var scale:Int { width > 0 && Double(pixelWidth) / Double(width) >= 1.5 ? 2 : 1 }
    var title:String { name + (width > 0 && height > 0 ? "  ·  \(width) × \(height)  \(scale)×" : "") }
    var pathID:String { id.addingPercentEncoding(withAllowedCharacters:.alphanumerics.union(CharacterSet(charactersIn:"-._~"))) ?? "" }
}

struct DisplayInventory {
    let os:RemoteOS, rows:[DisplayRow], managesVirtual:Bool, managesModes:Bool
    init(_ raw:[String:Any]) throws {
        guard let rawRows = raw["displays"] as? [[String:Any]] else { throw ViewerError("The host did not report its displays.") }
        os = RemoteOS(rawValue:(raw["platform"] as? String ?? "").lowercased()) ?? .unknown
        rows = rawRows.compactMap(DisplayRow.init)
        guard rows.count == rawRows.count, Set(rows.map(\.id)).count == rows.count else { throw ViewerError("The host reported ambiguous display identifiers.") }
        let virtual = raw["virtualDisplays"] as? Bool, modes = raw["displayModes"] as? Bool
        switch os {
        case .macos:
            // v2.4 macOS implements these routes but does not publish top-level flags.
            // Limit that fallback to versions known to implement the documented routes.
            let version = (raw["update"] as? [String:Any])?["current"] as? String
            let known = version?.hasPrefix("2.4.") == true
            managesVirtual = virtual ?? known
            managesModes = modes ?? known
        case .linux: managesVirtual = virtual == true; managesModes = modes == true
        case .windows:
            // Never install a Windows virtual-display driver from this viewer.
            managesVirtual = virtual == true && raw["virtualDisplayDriverInstalled"] as? Bool == true && raw["virtualDisplayDriverDisabled"] as? Bool != true
            managesModes = false // Windows advertises pixel resolutions, not Retina scales.
        case .unknown: managesModes = false; managesVirtual = false
        }
    }
    func row(_ id:String) -> DisplayRow? { rows.first { $0.id == id } }
    func allows(_ choice:DisplayChoice, current:String, created:String?) -> Bool {
        guard os != .unknown else { return false }
        switch choice {
        case .select(let id): return id != current && row(id) != nil
        case .add: return managesVirtual && !rows.contains(where:{$0.isVirtual})
        case .remove(let id):
            return managesVirtual && id != current && rows.count > 1 && row(current) != nil &&
                row(id)?.isVirtual == true && (os != .linux || id == created)
        case .scale(let id,let scale):
            guard managesModes, id == current, let d=row(id), [1,2].contains(scale),
                  d.scale != scale, d.width > 0, d.height > 0 else { return false }
            if os == .macos && !d.isVirtual { return d.modes.contains([d.width,d.height,scale]) }
            if os == .linux {
                // Upstream Linux's mode route targets the host managed output, not arbitrary
                // pre-existing compositor headless displays (even if marked isVirtual).
                return d.isVirtual && id == created && d.width <= 7680/scale && d.height <= 4320/scale
            }
            return os == .macos && d.isVirtual && d.width <= 8192/scale && d.height <= 8192/scale
        }
    }
}

@MainActor final class SessionDisplayPanel: NSObject, NSPopoverDelegate {
    typealias API = (String,String,[String:Any]?) async throws -> [String:Any]
    let sid:String
    let api:API, valid:()->Bool
    let target:(RemoteDisplay) throws -> StreamTarget, selected:(StreamTarget)->Void
    let hostName:String
    private var review:(DisplayChoice,String,String)?
    private(set) var reviewApply:NSButton?, reviewCancel:NSButton?
    private(set) var uncertainDisplay=false { didSet { stateChanged?() } }
    var stateChanged:(()->Void)?
    let pop = NSPopover(), stack = NSStackView()
    private var inventory:DisplayInventory?, current:String, created:String?
    private var notice = "", invalid = false
    private(set) var busy = false { didSet { stateChanged?() } }
    var task:Task<Void,Never>?
    private(set) var actions:[NSButton:DisplayChoice] = [:]
    init(sid:String,current:String,hostName:String,api:@escaping API,valid:@escaping ()->Bool,
         target:@escaping (RemoteDisplay) throws -> StreamTarget,selected:@escaping (StreamTarget)->Void) {
        self.sid=sid; self.current=current; self.api=api; self.valid=valid; self.target=target; self.selected=selected; self.hostName=hostName
        super.init()
        let vc=NSViewController(), scroll=NSScrollView()
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 7
        stack.edgeInsets = NSEdgeInsets(top:14,left:16,bottom:14,right:16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let doc=NSView(); doc.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:doc.leadingAnchor),
            stack.topAnchor.constraint(equalTo:doc.topAnchor),stack.trailingAnchor.constraint(equalTo:doc.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo:doc.bottomAnchor)])
        scroll.documentView=doc; scroll.hasVerticalScroller=true; scroll.drawsBackground=false
        vc.view=scroll; pop.contentViewController=vc; pop.behavior = .transient; pop.delegate=self
    }
    func popoverDidClose(_ notification:Notification) { review=nil; reviewApply=nil; reviewCancel=nil }
    func invalidate() { invalid=true; task?.cancel(); pop.close(); inventory=nil; actions.removeAll() }
    private func check() throws {
        guard !sid.isEmpty, sid.utf8.count <= 64,
              sid.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }),
              !invalid, valid(), !Task.isCancelled else { throw CancellationError() }
    }
    private func reload() async throws {
        try check()
        let raw=try await api("/api/status","GET",nil)
        try check(); inventory=try DisplayInventory(raw)
    }
    func open(at anchor:NSView) {
        guard !invalid, valid() else { return }
        if pop.isShown { pop.close(); return }
        review=nil
        if !busy { load() }
        render()
        pop.show(relativeTo:anchor.bounds,of:anchor,preferredEdge:.maxY)
    }
    @objc func load() {
        guard !busy,!invalid,valid() else { return }
        busy=true; notice=""; render()
        task=Task { [self] in
            defer { busy=false; if !invalid { render() } }
            do { try await reload() }
            catch { inventory=nil; if valid() { notice=error.localizedDescription } }
        }
    }
    private func label(_ text:String, heading:Bool=false) {
        let v=NSTextField(wrappingLabelWithString:text)
        v.font=heading ? .boldSystemFont(ofSize:13) : .systemFont(ofSize:11)
        v.textColor=heading ? .labelColor : .secondaryLabelColor
        v.preferredMaxLayoutWidth=318
        stack.addArrangedSubview(v)
    }
    private func add(_ title:String,_ action:DisplayChoice,on:Bool=false) {
        let b=NSButton(title:(on ? "✓  " : "")+title,target:self,action:#selector(tapped(_:)))
        b.bezelStyle = .rounded; b.controlSize = .small; b.lineBreakMode = .byTruncatingTail
        b.isEnabled = !busy && inventory?.allows(action,current:current,created:created) == true
        b.setAccessibilityLabel(title); b.toolTip=title
        stack.addArrangedSubview(b); actions[b]=action
        b.widthAnchor.constraint(lessThanOrEqualToConstant:318).isActive=true
    }
    private func render() {
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        actions.removeAll(); reviewApply=nil;reviewCancel=nil
        if let (_,title,detail)=review {
            label(title,heading:true);label(hostName+": "+detail)
            let cancel=NSButton(title:"Cancel",target:self,action:#selector(cancelReview))
            let apply=NSButton(title:"Apply",target:self,action:#selector(applyReview))
            cancel.bezelStyle = .rounded;apply.bezelStyle = .rounded
            stack.addArrangedSubview(NSStackView(views:[cancel,apply]))
            reviewApply=apply;reviewCancel=cancel
            sizePopover();return
        }
        label("Displays",heading:true)
        if let h=inventory {
            label(h.os.title+" host")
            for row in h.rows { add(row.title,.select(row.id),on:row.id==current) }
            if h.rows.isEmpty { label("No displays reported.") }
            if let d=h.row(current), h.managesModes, h.os == .macos || (h.os == .linux && d.isVirtual && d.id == created) {
                label(h.os == .macos ? "Retina scale" : "Virtual display scale",heading:true)
                for scale in [1,2] { add("\(scale)×",.scale(d.id,scale),on:scale == d.scale) }
                if !h.allows(.scale(d.id,d.scale == 1 ? 2 : 1),current:current,created:created) { label("No alternative scale at this resolution.") }
            } else if h.os == .windows { label("Windows uses pixel resolutions rather than Retina scale.") }
            else if h.os == .linux { label("Scaling is available only for a supported virtual display added in this session.") }
            if !h.rows.contains(where:{$0.isVirtual}) {
                if h.managesVirtual { add("Add virtual display…",.add) }
                else { label("Virtual display creation is unavailable on this host.") }
            }
            for d in h.rows where d.isVirtual && h.managesVirtual && (h.os != .linux || d.id == created) {
                add("Remove \(d.name)…",.remove(d.id))
                if d.id == current { label("Switch to another display before removing this one.") }
            }
        }
        if busy { label("Checking host…") }; if !notice.isEmpty { label(notice) }
        let refresh=NSButton(title:"Refresh",target:self,action:#selector(load))
        refresh.controlSize = .small;refresh.bezelStyle = .rounded;refresh.isEnabled = !busy
        stack.addArrangedSubview(refresh)
        sizePopover()
    }
    private func sizePopover() {
        let height=max(100,ceil(stack.fittingSize.height))
        pop.contentSize=NSSize(width:360,height:min(420,height))
        (pop.contentViewController?.view as? NSScrollView)?.documentView?.frame=NSRect(x:0,y:0,width:344,height:height)
    }
    @objc private func tapped(_ sender:NSButton) {
        guard let action=actions[sender], !busy,!invalid,valid(),
              inventory?.allows(action,current:current,created:created)==true else { return }
        let needsOK:(String,String)?
        switch action {
        case .add: needsOK=("Add virtual display?","Create a 1920 × 1080 (1×) display on the remote host. Your current display will stay selected.")
        case .remove(let id): needsOK=("Remove virtual display?","Remove \(inventory?.row(id)?.name ?? "this display") from the remote host.")
        case .scale(_,let scale): needsOK=("Change remote display scale?","Set the remote display to \(scale)× at the same logical resolution. This changes the host display, not just viewer zoom.")
        case .select: needsOK=nil
        }
        if let (title,details)=needsOK { review=(action,title,details); render();return }
        run(action)
    }
    @objc private func cancelReview() { review=nil;render() }
    @objc private func applyReview() {
        guard let (action,_,_)=review else { return }
        review=nil
        guard !busy,!invalid,valid() else { return }
        run(action)
    }
    private func run(_ action:DisplayChoice) {
        busy=true; render()
        var attemptedSwitch=false
        task=Task { [self] in
            defer { busy=false; if !invalid { render() } }
            do {
                try await reload()
                guard let h=inventory, h.allows(action,current:current,created:created) else { throw ViewerError("The display or its capabilities changed. Nothing was requested.") }
                try check()
                let result:[String:Any]
                switch action {
                case .select(let id):
                    guard let display=h.row(id)?.display else { throw ViewerError("Display unavailable.") }
                    let request=try target(display)
                    attemptedSwitch=true
                    result=try await api("/api/sessions/"+sid+"/display","POST",request.displayRequest)
                    try check(); current=id; uncertainDisplay=false;attemptedSwitch=false;selected(request)
                case .scale(let id,let s):
                    let d=h.row(id)!
                    result=try await api("/api/displays/"+d.pathID+"/mode","POST",["width":d.width,"height":d.height,"hiDPI":s==2])
                case .add:
                    result=try await api("/api/displays","POST",["width":1920,"height":1080,"hiDPI":false])
                    try check()
                    if let d=DisplayRow(result),d.isVirtual { created=d.id }
                case .remove(let id):
                    let d=h.row(id)!
                    result=try await api("/api/displays/"+d.pathID,"DELETE",nil)
                    try check(); if created==id { created=nil }
                }
                try check()
                notice=result["reconnectRequired"] as? Bool == true ? "Display changed. Reconnect to see the new mode." : ""
                try await reload()
            } catch {
                if !invalid && valid() {
                    if attemptedSwitch {
                        current="";uncertainDisplay=true
                        notice="Could not confirm the active display. Select a display or reconnect before enabling Control. "+error.localizedDescription
                    } else { notice=error.localizedDescription }
                    // A timed-out POST may have reached the host. Do not retry on its behalf.
                    do { try await reload() } catch { inventory=nil }
                }
            }
        }
    }
}

extension App {
    func bindDisplays(_ r:Receiver) {
        guard let sid=r.id, !sid.isEmpty else { return }
        let live = { [weak self,weak r] in
            guard let self,let r else { return false }; return self.peer === r && r.id==sid && !r.closed && self.audioTask == nil && self.modeTask == nil
        }
        displayPanel=SessionDisplayPanel(sid:sid,current:r.currentDisplayID,hostName:r.device.name,api:{ [weak r] route,method,body in
            guard let r,live() else { throw CancellationError() }
            return try await Host.shared.request(r.device,route,method,body)
        },valid:live,target:{ [weak self,weak r] display in
            guard let self,let r,live() else { throw CancellationError() }
            return r.device.target(display,viewerHz:self.viewerHz,mode:r.streamMode)
        },selected:{ [weak self,weak r] target in
            guard let self,let r,live() else { return }
            r.didSwitchDisplay(target)
            self.failedAutomaticFPS=nil
        })
        displayPanel?.stateChanged = { [weak self] in self?.updateMediaControls() }
        displaysButton.isEnabled=true
    }
    @objc func openDisplays() { guard let displayPanel, audioTask == nil, modeTask == nil else { return }; disarm(); displayPanel.open(at:displaysButton) }
}
