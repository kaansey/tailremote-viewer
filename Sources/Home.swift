// SPDX-License-Identifier: AGPL-3.0
import SwiftUI

@MainActor final class Dashboard: ObservableObject {
    let savedStatus:SavedDeviceStatusMonitor
    init(savedStatus:SavedDeviceStatusMonitor?=nil){
        self.savedStatus=savedStatus ?? SavedDeviceStatusMonitor()
        self.savedStatus.onVerifiedStatus={ [weak self] target,status in self?.reconcileStatus(target:target,status:status) }
    }
    private var pausedAdd=false
    @Published var library = Library() {didSet {
        let admitted=Set(library.devices.compactMap(SavedStatusTarget.init))
        for old in oldValue.devices where SavedStatusTarget(old).map({!admitted.contains($0)}) ?? false {
            if let key=sessionHost(old) {sessionErrors[key]=nil}
        }
        syncSavedStatus()
    }}
    @Published var startSessionsWithControl = false
    @Published var openSessions:[String:SessionPhase] = [:] {didSet {syncSavedStatus()}}
    private func syncSavedStatus() {
        savedStatus.configure(saved:library.devices,excluding:Set(openSessions.keys))
    }
    @Published var sessionErrors:[String:String] = [:]
    var disconnect: ((Device)->Void)?
    func phase(_ device:Device) -> SessionPhase? { sessionHost(device).flatMap { openSessions[$0] } }
    func sessionError(_ device:Device) -> String? {
        // Self-view is a supported host status, not a connection failure.
        guard !deviceStatus(device).isLocal else{return nil}
        return sessionHost(device).flatMap { sessionErrors[$0] }
    }
    private var infoTarget:SavedStatusTarget?
    private var infoTime:TimeInterval=0
    @Published var info: HostStatus? {didSet {
        infoTarget=info == nil ? nil : current.flatMap(SavedStatusTarget.init)
        infoTime=ProcessInfo.processInfo.systemUptime
    }}
    /// Choose the newest still-recent metadata. The independent sidebar
    /// monitor must be able to supersede an old busy/locked detail lookup.
    func deviceStatus(_ device:Device)->SavedReachability {
        let shared=savedStatus.observation(device)
        let detailed:SavedReachability? = infoTarget != nil && infoTarget==SavedStatusTarget(device) && ProcessInfo.processInfo.systemUptime-infoTime<=90 ? info?.savedReachability() : nil
        if let shared, shared.status != .checking, detailed==nil || shared.time>=infoTime {return shared.status}
        if let detailed {return detailed}
        return loading && current?.id==device.id ? .checking : shared?.status ?? .unknown
    }
    // Menu quick-connect still requires the shared identity-verified cache.
    // More recent detail metadata may veto a cached Available, never grant it.
    func menuStatus(_ device:Device)->SavedReachability {
        let latest=deviceStatus(device)
        let verified=savedStatus.state(device)
        if latest.blocksConnection {return latest}
        return latest == .available && verified.verified ? .available : verified
    }
    func connectionBlocked(_ device:Device)->Bool {deviceStatus(device).blocksConnection}
    func reconcileStatus(target:SavedStatusTarget,status:SavedReachability) {
        guard status.verified,let device=library.devices.first(where:{SavedStatusTarget($0)==target}),
              let key=sessionHost(device),let prior=sessionErrors[key] else{return}
        // Only clear conflicts actually explained/resolved by fresh metadata.
        // Preserve unrelated codec/network/transfer and reverse-control errors.
        if status.isLocal || (status == .available && [HostStatus.busyMessage,HostSessionEnd.locked.message,HostOfferConflict.localDevice.message].contains(prior)) ||
            (status == .busy && prior == HostStatus.busyMessage) || (status == .locked && prior == HostSessionEnd.locked.message) {sessionErrors[key]=nil}
    }
    @Published var loading = false
    @Published var error = ""
    @Published var closing = false
    @Published var issue = ""
    @Published var removing = false
    // Keep a valid draft until the editor has fully disappeared. SwiftUI can
    // update a field's binding during the transition back to the device page.
    @Published var draft = Device()
    @Published var isEditing = false
    @Published var addingDevice = false
    @Published var discoveryDemo = false // enabled only by isolated offline app fixture
    @Published var addGeneration = UUID()
    private(set) var searchOnAdd = false
    func beginAdd(search:Bool) {
        editing = nil
        searchOnAdd = search
        addGeneration = UUID()
        addingDevice = true
    }
    func manualAdd(_ address:String) {
        editing = Device(origin:address)
    }
    var editing:Device? {
        get { isEditing ? draft : nil }
        set {
            issue = ""
            removing = false
            if let value = newValue { draft = value }
            isEditing = newValue != nil
            addingDevice = false
        }
    }
    private var lookup: Task<Void,Never>?
    private var generation = UUID()
    private var file:URL?
    var launch: (() -> Void)?
    var current: Device? { library.current }

    func load(at file:URL?, probe:Bool) {
        self.file = file
        do {
            if let file { library = try Library.read(from:file) }
            if current == nil { beginAdd(search:false) }
            else if probe { refresh() }
        } catch { self.error = "Unable to load devices. \(error.localizedDescription)" }
    }
    func commit(_ updated: Library) throws {
        if let file { try updated.write(to:file) }
        library = updated
    }
    func select(_ id:UUID,probe:Bool=true) {
        var next = library
        next.selected = id
        do { try commit(next); editing = nil; if probe {refresh()} else {cancelLookup();info=nil;error=""} }
        catch { self.error = error.localizedDescription }
    }
    func update(_ change:(inout Device)->Void) {
        guard var d = current, phase(d) == nil else { return }
        change(&d)
        do {
            var next = library
            try next.save(d)
            try commit(next)
            error = ""
        } catch { self.error = error.localizedDescription }
    }
    func store(_ d:Device, probe:Bool = true) throws {
        var next = library
        var item = d
        guard phase(d) == nil else { throw ViewerError("Disconnect this computer before editing its saved entry.") }
        if let old = next.devices.first(where: { $0.id == item.id }),
           try item.normalized().origin != old.origin { item.display = "" }
        try next.save(item)
        try commit(next)
        editing = nil
        if probe { refresh() }
    }
    func remove(_ id:UUID) {
        guard !library.devices.contains(where:{$0.id == id && phase($0) != nil}) else { return }
        var next = library
        next.remove(id)
        do {
            try commit(next)
            editing = nil
            if current == nil { beginAdd(search:false) }
            refresh()
        } catch { self.error = error.localizedDescription }
    }
    func suspendHiddenHub() {
        cancelLookup()
        // Remove the discovery view so its onDisappear cancels Bonjour and
        // peer requests. Preserve manual editors and do not rescan on reopen.
        if addingDevice {pausedAdd=true;addingDevice=false}
    }
    func resumeHiddenHub(probe:Bool) {
        if pausedAdd {pausedAdd=false;beginAdd(search:false)}
        else if current == nil && !isEditing && !addingDevice {beginAdd(search:false)}
        else if probe && !isEditing && !addingDevice {refresh()}
    }
    func cancelLookup() {
        lookup?.cancel()
        generation = UUID()
        loading = false
    }
    func refresh(userInitiated:Bool=false) {
        cancelLookup()
        info = nil
        error = ""
        guard let item = current else { return }
        if userInitiated,let key=sessionHost(item) {sessionErrors[key]=nil}
        let token = generation
        loading = true
        lookup = Task { [weak self] in
            do {
                let (snapshot,_) = try await Host.inspect(item)
                guard let self, self.generation == token else { return }
                self.info = snapshot
                if let target=SavedStatusTarget(item) {self.reconcileStatus(target:target,status:snapshot.savedReachability())}
                self.loading = false
            } catch {
                guard let self, self.generation == token else { return }
                self.error = error.localizedDescription
                self.loading = false
            }
        }
    }
}

struct DeviceEditor: View {
    @ObservedObject var model: Dashboard
    @Binding var draft: Device
    @FocusState private var focus: Bool
    var existing:Bool { model.library.devices.contains { $0.id == draft.id } }
    var body: some View {
        VStack(alignment:.leading,spacing:22) {
            TinyHeading(text:"DEVICE LIBRARY")
            HStack(spacing:16) {
                HostGlyph(symbol:existing ? "display" : "plus")
                VStack(alignment:.leading,spacing:3) {
                    Text(existing ? "Edit device" : "Add a device").font(.system(size:29,weight:.semibold))
                    Text(existing ? "Update this saved connection." : "Connect a computer on your tailnet.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            VStack(alignment:.leading,spacing:16) {
                VStack(alignment:.leading,spacing:6) {
                    Text("Host address").font(.headline)
                    TextField("computer.example.ts.net:7443",text:$draft.origin)
                        .focused($focus).textFieldStyle(.roundedBorder).controlSize(.large)
                        .accessibilityLabel("Host address")
                    Text("Use the HTTPS address shown by TailRemote. The default port is 7443.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false, vertical:true)
                }
                VStack(alignment:.leading,spacing:6) {
                    Text("Device name").font(.headline)
                    TextField("Optional",text:$draft.name).textFieldStyle(.roundedBorder).controlSize(.large)
                        .accessibilityLabel("Device name")
                }
            }.padding(18).modifier(WorkspaceSurface(radius:18))
            if !model.issue.isEmpty { Label(model.issue,systemImage:"exclamationmark.circle").foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
            HStack(spacing:9) {
                if existing {
                    Button("Remove…", role:.destructive) { model.removing = true }.foregroundStyle(.red)
                        .alert("Remove this device?",isPresented:$model.removing) {
                            Button("Remove",role:.destructive) { model.remove(draft.id) }
                            Button("Cancel",role:.cancel) {}
                        } message:{ Text("This removes the saved entry from this Mac only.") }
                }
                Spacer()
                if !existing { Button("Back to discovery") { model.beginAdd(search:false) } }
                if model.current != nil { Button("Cancel") { model.editing = nil }.keyboardShortcut(.cancelAction) }
                Button(existing ? "Save changes" : "Save device") {
                    do { try model.store(draft) } catch { model.issue = error.localizedDescription }
                }.modifier(AccentButton()).keyboardShortcut(.defaultAction).disabled(draft.origin.isEmpty)
            }
        }.onAppear { focus = true }
    }
}

struct Home: View {
    @ObservedObject var model: Dashboard
    @ObservedObject private var savedStatus:SavedDeviceStatusMonitor
    @Environment(\.colorScheme) var scheme
    init(model:Dashboard) {_model=ObservedObject(wrappedValue:model);_savedStatus=ObservedObject(wrappedValue:model.savedStatus)}
    static func bundleVersion(_ bundle:Bundle = .main)->String? {
        guard let value=bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String,!value.isEmpty else{return nil}
        return value
    }
    var body: some View {
        GeometryReader { geo in
            let tight = geo.size.width < 820
            HStack(spacing:0) {
                sidebar(width:tight ? 182 : 218)
                Divider()
                VStack(spacing:0) {
                    GeometryReader { area in
                        ScrollView {
                            VStack(alignment:.leading,spacing:0) {
                                if model.addingDevice {
                                    AddDevicePicker(dashboard:model,autoSearch:model.searchOnAdd,demo:model.discoveryDemo).id(model.addGeneration)
                                } else if model.isEditing {
                                    DeviceEditor(model:model,draft:$model.draft).id(model.draft.id)
                                } else if let device = model.current {
                                    settings(device)
                                } else {
                                    Text(model.error.isEmpty ? "Add a device to get started." : model.error)
                                }
                            }.frame(maxWidth:580,alignment:.leading)
                                .padding(.horizontal,tight ? 22 : 36).padding(.vertical,24)
                                .frame(maxWidth:.infinity,minHeight:area.size.height,alignment:.center)
                        }
                    }
                    Divider()
                    HStack(spacing:6) {
                        Image(systemName:"lock.shield").font(.system(size:12))
                        Text("Tailscale connections only").font(.caption)
                        Spacer(minLength:12)
                        if let version=Self.bundleVersion() {
                            Text("v"+version).font(.system(.caption,design:.monospaced))
                                .lineLimit(1).fixedSize()
                                .accessibilityLabel("Version "+version)
                        }
                    }.foregroundStyle(.secondary).padding(.leading,tight ? 22 : 30)
                        .padding(.trailing,65).frame(height:48)
                }
            }.background(WorkspaceBackdrop())
        }.disabled(model.closing)
    }

    private func sidebar(width:CGFloat) -> some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10) {
                RelayMark(size:34)
                Text("TailRemote").font(.system(size:18,weight:.semibold)).tracking(-0.45)
            }.padding(.horizontal,16).padding(.top,22).padding(.bottom,30)
            HStack(spacing:4) {
                TinyHeading(text:"SAVED DEVICES").lineLimit(1).minimumScaleFactor(0.82)
                Spacer(minLength:0)
                Text("\(model.library.devices.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .padding(.horizontal,6).background(.primary.opacity(0.06),in:Capsule())
                Button {savedStatus.refresh()} label: {
                    Image(systemName:"arrow.clockwise").font(.system(size:12,weight:.semibold)).frame(width:22,height:22)
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                    .disabled(savedStatus.checking || !savedStatus.visible || !savedStatus.hasTargets)
                    .help("Refresh saved computer statuses").accessibilityLabel("Refresh saved computer statuses")
            }.padding(.horizontal,14)
            ScrollView {
                VStack(spacing:6) {
                    if model.library.devices.isEmpty {
                        Text("Your saved computers will appear here.").font(.callout).foregroundStyle(.secondary)
                            .frame(maxWidth:.infinity,alignment:.leading).padding(10)
                    }
                    ForEach(model.library.devices) { device in
                        let active = device.id == model.current?.id && !model.isEditing && !model.addingDevice
                        let status=model.menuStatus(device)
                        let phase=model.phase(device)
                        let badge=phase?.rawValue ?? status.rawValue
                        Button { model.select(device.id) } label: {
                            HStack(spacing:10) {
                                Image(systemName:"display").font(.system(size:16,weight:.medium))
                                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
                                    .frame(width:24)
                                VStack(alignment:.leading,spacing:3) {
                                    Text(device.name).font(.system(size:13,weight:active ? .semibold : .medium)).lineLimit(1)
                                    Text(URL(string:device.origin)?.host ?? device.origin).font(.caption)
                                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    HStack(spacing:5) {
                                        Circle().fill(phase?.tint ?? status.tint).frame(width:7,height:7).accessibilityHidden(true)
                                        Text(badge).font(.system(size:11,weight:.medium)).lineLimit(1)
                                    }.foregroundStyle(.secondary)
                                }
                                Spacer(minLength:0)
                                if active { Image(systemName:"chevron.right").font(.system(size:9,weight:.bold)).foregroundStyle(.secondary) }
                            }.padding(.horizontal,10).padding(.vertical,10)
                                .frame(maxWidth:.infinity,alignment:.leading)
                                .background(active ? Color.accentColor.opacity(scheme == .dark ? 0.21 : 0.10) : .clear,
                                            in:RoundedRectangle(cornerRadius:11,style:.continuous))
                                .overlay(RoundedRectangle(cornerRadius:11,style:.continuous)
                                    .strokeBorder(active ? Color.accentColor.opacity(0.16) : .clear))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                         .accessibilityLabel(device.name)
                         .accessibilityValue(Self.statusAccessibilityValue(badge:badge,selected:active))
                         .accessibilityAddTraits(active ? .isSelected : [])
                         .help(phase != nil ? badge : status.explanation)
                    }
                }.padding(.horizontal,9).padding(.vertical,10)
            }
            Divider().padding(.horizontal,14)
            Button { model.beginAdd(search:true) } label: {
                Label("Add device",systemImage:"plus").font(.system(size:12,weight:.semibold))
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,6)
            }.buttonStyle(.plain).padding(.horizontal,19).frame(height:48).help("Discover or manually add a TailRemote computer")
        }.frame(width:width).background(Color(nsColor:.controlBackgroundColor).opacity(scheme == .dark ? 0.42 : 0.58))
    }

    static func statusAccessibilityValue(badge:String,selected:Bool)->String {
        selected ? "Selected, "+badge : badge
    }

    func hostCap(_ device:Device) -> Int {
        guard let displays = model.info?.displays else { return 120 }
        let chosen = device.display.isEmpty ? (displays.first(where: { $0.primary }) ?? displays.first) :
            displays.first(where: { $0.id == device.display })
        return chosen?.fpsCap ?? 60
    }

    private func streamHint(_ device:Device) -> String {
        if model.phase(device) != nil { return "Change mode inside the session. Reconnect for other settings." }
        if device.mode == .dataSaver { return "Data Saver limits video to 30 fps and 3 Mbps. Maxxing restores your frame rate." }
        if device.frameRate == .automatic { return "Automatic matches the Mac and remote displays, up to 120 fps." }
        if device.frameRate.rawValue > hostCap(device) { return "This display supports up to \(hostCap(device)) fps." }
        return "Stream limits don’t change the remote desktop’s resolution."
    }

    func settings(_ device:Device) -> some View {
        let phase = model.phase(device)
        return VStack(alignment:.leading,spacing:19) {
            VStack(alignment:.leading,spacing:13) {
            TinyHeading(text:"REMOTE DEVICE")
            HStack(alignment:.center,spacing:15) {
                HostGlyph(symbol:"desktopcomputer")
                VStack(alignment:.leading,spacing:4) {
                    Text(device.name).font(.system(size:30,weight:.semibold)).tracking(-0.8).lineLimit(1)
                    Text(device.origin).font(.system(size:12,design:.monospaced))
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                Spacer(minLength:4)
                Button { model.editing = device } label: { Image(systemName:"pencil") }
                    .buttonStyle(.bordered).buttonBorderShape(.circle).help("Edit device").accessibilityLabel("Edit device").disabled(phase != nil)
            }
            let reachability=model.deviceStatus(device)
            HStack(spacing:7) {
                Image(systemName:phase == nil ? reachability.symbol : "rectangle.stack.fill")
                    .foregroundStyle(phase?.tint ?? reachability.tint)
                Text(phase?.rawValue ?? (reachability == .unknown ? "Status unavailable" : reachability.rawValue))
                    .font(.system(size:12,weight:.semibold))
                if let info = model.info, info.platform != .unknown {
                    Text("·  \(info.platform.title)").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.refresh(userInitiated:true);savedStatus.refresh() } label: { Label("Refresh",systemImage:"arrow.clockwise").font(.caption) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Refresh device status and displays")
            }.padding(.top,3)
            if phase==nil && reachability.isLocal {
                Label(reachability.explanation,systemImage:"laptopcomputer").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            } else if reachability == .locked,phase==nil {
                Label(model.info?.lockExplanation ?? SavedReachability.locked.explanation,systemImage:"lock").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            } else if reachability == .busy,phase==nil {
                Text("Another viewer is connected. Disconnect it on that device before connecting here.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            }.modifier(DeviceIdentityCard())

            VStack(alignment:.leading,spacing:8) {
                TinyHeading(text:"STREAM SETTINGS")
                VStack(spacing:0) {
                    SelectionRow(icon:"display",label:"Display") {
                        Picker("Display",selection:Binding(get:{device.display},set:{ id in model.update { $0.display = id } })) {
                            Text("Primary").tag("")
                            if !device.display.isEmpty && !(model.info?.displays.contains(where:{$0.id == device.display}) ?? false) {
                                Text("Saved display · \(device.display)").tag(device.display)
                            }
                            ForEach(model.info?.displays ?? []) { d in Text(d.title).tag(d.id) }
                        }
                    }
                    separator
                    SelectionRow(icon:"arrow.up.left.and.arrow.down.right",label:"Resolution") {
                        Picker("Stream resolution",selection:Binding(get:{device.size},set:{ size in model.update { $0.size = size } })) {
                            ForEach(StreamSize.allCases,id:\.self) { size in Text(size.title).tag(size) }
                        }
                    }
                    separator
                    SelectionRow(icon:"speedometer",label:"Mode") {
                        Picker("Stream mode",selection:Binding(get:{device.mode},set:{ mode in model.update { $0.streamMode=mode } })) {
                            ForEach(StreamMode.allCases,id:\.self) { mode in Text(mode.title).tag(mode) }
                        }
                    }
                    separator
                    SelectionRow(icon:"gauge.with.dots.needle.67percent",label:"Frame rate") {
                        Picker("Frame rate",selection:Binding(get:{device.frameRate},set:{ value in model.update { $0.frameRate = value } })) {
                            ForEach(FrameRate.allCases,id:\.self) { rate in
                                Text(rate.title).tag(rate).disabled(rate.rawValue > hostCap(device))
                            }
                        }
                    }
                    separator
                    SelectionRow(icon:"film",label:"Video codec") {
                        Picker("Video codec",selection:Binding(get:{device.codec},set:{ codec in model.update { $0.codec = codec } })) {
                            Text("Automatic").tag("Auto"); Text("HEVC").tag("H265"); Text("H.264").tag("H264")
                        }
                    }
                }.padding(.vertical,4).modifier(WorkspaceSurface(radius:15)).disabled(phase != nil)
                Text(streamHint(device))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if let error = model.sessionError(device), phase == nil {
                Label(error,systemImage:"exclamationmark.circle").foregroundStyle(.red)
                    .font(.callout).fixedSize(horizontal:false,vertical:true)
            }
            if !model.error.isEmpty && phase == nil && !model.deviceStatus(device).isLocal {
                Label(model.error,systemImage:"exclamationmark.circle").foregroundStyle(.red)
                    .font(.callout).fixedSize(horizontal:false,vertical:true)
            }
            HStack(spacing:12) {
                Image(systemName:phase == nil ? (model.startSessionsWithControl ? "cursorarrow.rays" : "eye") : "rectangle.on.rectangle").foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:2) {
                    Text(phase == nil ? (model.deviceStatus(device).isLocal ? "Local device" : model.startSessionsWithControl ? "Control on when ready" : "View only at first") : "Independent session").font(.system(size:13,weight:.semibold))
                    Text(phase == nil ? (model.deviceStatus(device).isLocal ? "View this Mac on another computer or phone." : model.startSessionsWithControl ? "Only if this session remains focused." : "Enable Control inside the session.") : "Control follows the focused, armed window.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength:4)
                if phase != nil && phase != .disconnecting {
                    Button { model.disconnect?(device) } label: { Image(systemName:"power") }
                        .help("Disconnect this computer").accessibilityLabel("Disconnect this computer")
                }
                Button { model.launch?() } label: {
                    HStack(spacing:8) { Text(phase == nil ? (model.deviceStatus(device).isLocal ? "This Mac" : "Connect") : "Show window"); Image(systemName:phase == nil ? (model.deviceStatus(device).isLocal ? "laptopcomputer" : "arrow.right") : "rectangle.on.rectangle") }
                        .fontWeight(.semibold).padding(.horizontal,5)
                }.modifier(AccentButton()).keyboardShortcut(.defaultAction)
                .disabled(phase == .disconnecting || (phase == nil && model.connectionBlocked(device)))
            }.padding(.vertical,3)
        }
    }
    private var separator: some View { Divider().padding(.leading,43).padding(.trailing,15).opacity(0.62) }
}
