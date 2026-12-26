// SPDX-License-Identifier: AGPL-3.0
import SwiftUI

@MainActor struct AddDevicePicker: View {
    @ObservedObject var dashboard:Dashboard
    let autoSearch:Bool
    let demo:Bool
    @StateObject private var model=DiscoveryModel()
    @State private var address=""
    @State private var review:DiscoveryCandidate?
    @State private var issue:String?
    @State private var started=false
    init(dashboard:Dashboard,autoSearch:Bool,demo:Bool=false) {
        self.dashboard=dashboard;self.autoSearch=autoSearch;self.demo=demo
    }
    private var savedOrigins:Set<String> {
        Set(dashboard.library.devices.compactMap{DiscoveryEndpoint($0.origin)?.origin})
    }
    private var newCount:Int {model.devices.filter{!savedOrigins.contains($0.id)}.count}
    private var unverified:[DiscoveryCandidate] {
        model.nearby.filter{ hint in !model.devices.contains(where:{$0.id==hint.id}) && !savedOrigins.contains(hint.id)}
    }
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            TinyHeading(text:"DEVICE LIBRARY")
            HStack(alignment:.center,spacing:16) {
                HostGlyph(symbol:"antenna.radiowaves.left.and.right")
                VStack(alignment:.leading,spacing:4) {
                    Text("Add a device").font(.system(size:29,weight:.semibold))
                    Text("Discover computers running TailRemote.").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
            }
            HStack(alignment:.center,spacing:12) {
                VStack(alignment:.leading,spacing:6) {
                    HStack(spacing:6) {
                        if model.searching { ProgressView().controlSize(.small) }
                        else {Image(systemName:"network").foregroundStyle(.teal)}
                        Text(model.searching ? "Finding computers…" : started ? "\(newCount) new · \(model.devices.count) verified" : "Find your computers").font(.headline)
                    }
                    Text("Nearby hosts and peers of saved devices, verified over private HTTPS. Nothing connects automatically.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    if let notice=model.notice {Text(notice).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
                    if model.localUnavailable {
                        Label("Nearby discovery unavailable. Check Local Network permission or use a known address.",systemImage:"wifi.exclamationmark")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                }
                Spacer(minLength:5)
                Button(model.searching ? "Stop" : started ? "Refresh" : "Find devices") {
                    if model.searching {model.stop()} else {search()}
                }.modifier(AccentButton()).accessibilityHint("Checks host metadata only")
            }.modifier(DeviceIdentityCard())

            if !model.devices.isEmpty {
                VStack(alignment:.leading,spacing:8) {
                    TinyHeading(text:"VERIFIED TAILREMOTE COMPUTERS")
                    VStack(spacing:0) {
                        ForEach(model.devices) { item in
                            verifiedRow(item)
                            if item.id != model.devices.last?.id {Divider().padding(.leading,66)}
                        }
                    }.modifier(WorkspaceSurface(radius:18))
                }
            }

            if !unverified.isEmpty {
                VStack(alignment:.leading,spacing:8) {
                    TinyHeading(text:"NEARBY · NOT YET VERIFIED")
                    Text("Review the exact address before checking a new discovery source.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    VStack(spacing:0) {
                        ForEach(unverified) { candidate in
                            candidateRow(candidate)
                            if candidate.id != unverified.last?.id {Divider().padding(.leading,66)}
                        }
                    }.modifier(WorkspaceSurface(radius:18))
                }
            }
            VStack(alignment:.leading,spacing:10) {
                TinyHeading(text:"KNOWN ADDRESS")
                TextField("computer.example.ts.net:7443", text:$address)
                    .textFieldStyle(.roundedBorder).controlSize(.large).accessibilityLabel("Known private HTTPS address")
                HStack(spacing:10) {
                    Button {reviewTypedAddress()} label: {Label("Check host & find peers",systemImage:"magnifyingglass")}
                        .disabled(address.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    Spacer(minLength:4)
                    Button {model.stop();dashboard.manualAdd(address)} label: {Label("Add manually",systemImage:"pencil")}
                }
                Text("Away from home, check one trusted host to find its same-tailnet peers. You can also save an address manually while its computer is offline.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }.padding(16).modifier(WorkspaceSurface(radius:18))
            if let issue {
                Label(issue,systemImage:"exclamationmark.circle").font(.callout).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)
            }
            if dashboard.current != nil {
                HStack {Spacer();Button("Cancel") {model.stop();dashboard.editing=nil}.keyboardShortcut(.cancelAction)}
            }
        }
        .onAppear { if autoSearch || demo {search()} }
        .onDisappear {model.stop()}
        .alert("Check this host?", isPresented: Binding(get:{review != nil},set:{if !$0{review=nil}}),presenting:review) { candidate in
            Button("Check private HTTPS address") {
                issue=nil;review=nil;started=true;model.check(candidate)
            }
            Button("Cancel",role:.cancel){review=nil}
        } message: { candidate in
            Text("Verify \(candidate.endpoint.origin) over Tailscale and look for TailRemote peers on the same tailnet? No remote control, wake or connection will be started.")
        }
    }
    private func search() {started=true;issue=nil;model.start(saved:dashboard.library.devices,demo:demo)}
    private func reviewTypedAddress() {
        guard let endpoint=DiscoveryEndpoint(address,userEntered:true) else {
            issue="Enter a private TailRemote HTTPS address such as computer.example.ts.net:7443."
            return
        }
        issue=nil;review=DiscoveryCandidate(endpoint:endpoint,advertisedName:nil)
    }
    private func glyph(_ item:DiscoveredDevice)->String {
        if item.deviceType == "laptop" {return "laptopcomputer"}
        return item.platform == "macos" ? "desktopcomputer" : "display"
    }
    private func verifiedRow(_ item:DiscoveredDevice)->some View {
        let saved=savedOrigins.contains(item.id)
        return HStack(spacing:12) {
            HostGlyph(symbol:glyph(item),size:42)
            VStack(alignment:.leading,spacing:3) {
                Text(item.name).font(.system(size:14,weight:.semibold)).lineLimit(1)
                HStack(spacing:5) {
                    Circle().fill(item.sameDevice ? Color.secondary : item.viewing || item.sessionLocked ? .orange : .green).frame(width:6,height:6).accessibilityHidden(true)
                    Text(item.osTitle+" · "+(item.sameDevice ? "This Mac" : item.sessionLocked ? "Online · Locked" : item.viewing ? "Online · In use" : "Online")).font(.caption).foregroundStyle(.secondary)
                }
                Text(item.endpoint.origin).font(.system(size:10,design:.monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength:8)
            if saved {
                Label("Saved",systemImage:"checkmark.circle.fill").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            } else if item.sameDevice {
                Label("Local device",systemImage:"laptopcomputer").font(.caption).foregroundStyle(.secondary).help(HostOfferConflict.localDevice.message)
            } else {
                Button {
                    do {try dashboard.store(item.device,probe:!demo);model.stop()}
                    catch {issue=error.localizedDescription}
                } label:{Label("Add",systemImage:"plus")}
                .modifier(AccentButton()).accessibilityLabel("Add \(item.name)")
            }
        }.padding(.horizontal,13).padding(.vertical,11)
        .accessibilityElement(children:.contain)
    }
    private func candidateRow(_ item:DiscoveryCandidate)->some View {
        HStack(spacing:12) {
            HostGlyph(symbol:"questionmark",size:42)
            VStack(alignment:.leading,spacing:3) {
                Text(item.advertisedName ?? "Nearby computer").font(.system(size:14,weight:.medium)).lineLimit(1)
                Text(item.endpoint.origin).font(.system(size:10,design:.monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength:8)
            Button("Check…"){issue=nil;review=item}.accessibilityLabel("Check \(item.endpoint.origin)")
        }.padding(.horizontal,13).padding(.vertical,11)
    }
}
