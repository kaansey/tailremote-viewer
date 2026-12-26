// SPDX-License-Identifier: AGPL-3.0
import AppKit
import SwiftUI
import Sparkle

@MainActor final class ViewerUpdates:NSObject,ObservableObject,SPUUpdaterDelegate,SPUStandardUserDriverDelegate {
    private weak var app:App?
    private let fixtureMode:Bool
    private var controller:SPUStandardUpdaterController!
    private var preferencesPanel:NSPanel?
    private var stagedInstall:(()->Void)?
    private var observers:[NSKeyValueObservation]=[]
    @Published private(set) var automaticChecks=false
    @Published private(set) var automaticInstall=false
    @Published private(set) var pendingVersion:String?
    @Published private(set) var status="Check for signed TailRemote Viewer updates."
    @Published private(set) var flowActive=false
    @Published private(set) var available=false
    var currentVersion:String {Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "Unknown"}
    var blocksConnection:Bool {flowActive}
    var sessionBusy:Bool {
        guard let app else{return true}
        return app.terminating || app.peer != nil || app.pending != nil || app.cleanup != nil || app.transferTask != nil || !app.children.isEmpty || app.win.attachedSheet != nil
    }
    init(app:App,fixtureMode:Bool=false) {
        self.app=app;self.fixtureMode=fixtureMode;super.init()
        let bundle=Bundle.main
        let key=bundle.object(forInfoDictionaryKey:"SUPublicEDKey") as? String
        guard fixtureMode || (bundle.bundleIdentifier==UpdatePolicy.bundleID && UpdatePolicy.validKey(key) && bundle.object(forInfoDictionaryKey:"SUFeedURL") as? String==UpdatePolicy.feed) else {
            status="Updates are unavailable in this unconfigured or preview build.";return
        }
        controller=SPUStandardUpdaterController(startingUpdater:false,updaterDelegate:self,userDriverDelegate:self)
        // Debug fixture never starts Sparkle or contacts a feed. Main build opt-in
        // comes from Info.plist and saved Sparkle preferences, not hardcoded runtime writes.
        if fixtureMode {available=true;status="Automatic updates are off by default.";return}
        available=true
        controller.startUpdater()
        synchronizePreferences()
        observers=[controller.updater.observe(\.automaticallyChecksForUpdates,options:[.new]){[weak self] _,_ in DispatchQueue.main.async{self?.synchronizePreferences()}},controller.updater.observe(\.automaticallyDownloadsUpdates,options:[.new]){[weak self] _,_ in DispatchQueue.main.async{self?.synchronizePreferences()}}]
    }
    private func synchronizePreferences(){
        guard !fixtureMode,let controller else{return}
        automaticChecks=controller.updater.automaticallyChecksForUpdates
        automaticInstall=controller.updater.automaticallyDownloadsUpdates
    }
    func setAutomaticChecks(_ enabled:Bool){
        guard available,pendingVersion==nil,!flowActive,!sessionBusy else{return}
        if fixtureMode {automaticChecks=enabled;if !enabled{automaticInstall=false};return}
        if !enabled{controller.updater.automaticallyDownloadsUpdates=false}
        controller.updater.automaticallyChecksForUpdates=enabled
        synchronizePreferences()
    }
    func setAutomaticInstall(_ enabled:Bool){
        guard available,pendingVersion==nil,!flowActive,!sessionBusy else{return}
        if fixtureMode {automaticInstall=enabled;if enabled{automaticChecks=true};return}
        if enabled{controller.updater.automaticallyChecksForUpdates=true}
        controller.updater.automaticallyDownloadsUpdates=enabled
        synchronizePreferences()
    }
    func check(){
        guard available,!fixtureMode else{return}
        guard !sessionBusy else{status="Disconnect all sessions and finish transfers before checking for updates.";message(status);return}
        if pendingVersion != nil {restartToUpdate();return}
        guard controller.updater.canCheckForUpdates,!flowActive else{status="An update check is already in progress.";return}
        controller.checkForUpdates(nil)
    }
    func restartToUpdate(){
        guard !fixtureMode,!sessionBusy,!flowActive,let stagedInstall,let pendingVersion else{return}
        let alert=NSAlert();alert.messageText="Install TailRemote Viewer \(pendingVersion)?";alert.informativeText="The signed update is ready. TailRemote Viewer will close and restart. Your saved devices and preferences are kept.";alert.addButton(withTitle:"Install and Restart");alert.addButton(withTitle:"Not Now")
        guard alert.runModal() == .alertFirstButtonReturn,!sessionBusy else{return}
        flowActive=true;status="Installing the verified update…";stagedInstall()
    }
    func connectionBlocked(){message("Finish or dismiss the software update first, then connect to your remote computer.")}
    private func message(_ text:String){
        let alert=NSAlert();alert.messageText="Software Update";alert.informativeText=text;alert.addButton(withTitle:"OK");alert.runModal()
    }
    func showPreferences(){
        synchronizePreferences()
        if let preferencesPanel{preferencesPanel.makeKeyAndOrderFront(nil);return}
        let host=NSHostingController(rootView:UpdatePreferencesView(model:self))
        let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:480,height:355),styleMask:[.titled,.closable,.utilityWindow],backing:.buffered,defer:false)
        panel.title="Software Update";panel.contentViewController=host;panel.isReleasedWhenClosed=false;panel.center();preferencesPanel=panel;panel.makeKeyAndOrderFront(nil)
    }
    // Feed never comes from user defaults, a remote computer, or arbitrary input.
    func feedURLString(for updater:SPUUpdater)->String? {UpdatePolicy.feed}
    func updater(_ updater:SPUUpdater,mayPerform updateCheck:SPUUpdateCheck) throws {
        guard !fixtureMode,available,!sessionBusy else{throw refusal("Updates wait until all remote sessions and transfers are finished.")}
        flowActive=true;status="Checking for signed updates…"
    }
    func updater(_ updater:SPUUpdater,shouldProceedWithUpdate item:SUAppcastItem,updateCheck:SPUUpdateCheck) throws {
        let current=Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? ""
        guard !sessionBusy,UpdatePolicy.allowUpdate(signed:item.signingValidationStatus == .succeeded,build:item.versionString,installedBuild:current,version:item.displayVersionString,url:item.fileURL,length:item.contentLength,regularApplication:item.installationType=="application",delta:item.isDeltaUpdate,informational:item.isInformationOnlyUpdate) else{throw refusal("The update is not an allowed signed Apple Silicon release, or a session is active.")}
        flowActive=true;status="Verified update metadata for \(item.displayVersionString)."
    }
    func updater(_ updater:SPUUpdater,willInstallUpdateOnQuit item:SUAppcastItem,immediateInstallationBlock installHandler:@escaping ()->Void)->Bool {
        // Sparkle has verified and staged the update. Let remote sessions continue.
        // Returning true stalls reminder/restart scheduling; never invoke the
        // handler automatically. Sparkle installs when the user normally quits.
        stagedInstall=installHandler;pendingVersion=item.displayVersionString;flowActive=false;status="Verified update ready — installs on your next quit."
        return true
    }
    func updater(_ updater:SPUUpdater,didFinishUpdateCycleFor updateCheck:SPUUpdateCheck,error:Error?){
        flowActive=false
        if pendingVersion != nil{return}
        status=error == nil ? "Update check complete." : "No update installed. You can check again later."
    }
    func updater(_ updater:SPUUpdater,didAbortWithError error:Error){
        flowActive=false
        if pendingVersion==nil{status="No update installed. You can check again later."}
    }
    func refusal(_ text:String)->NSError {NSError(domain:"TailRemoteViewer.UpdatePolicy",code:1,userInfo:[NSLocalizedDescriptionKey:text])}
}

@MainActor struct UpdatePreferencesView:View {
    @ObservedObject var model:ViewerUpdates
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            HStack(spacing:14){
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:58,height:58)
                VStack(alignment:.leading,spacing:3){Text("TailRemote Viewer").font(.title2.weight(.semibold));Text("Version \(model.currentVersion)").foregroundStyle(.secondary)}
                Spacer();Image(systemName:"arrow.triangle.2.circlepath").font(.title2.weight(.semibold)).foregroundStyle(.secondary)
            }
            Divider()
            Toggle("Automatically check for updates",isOn:Binding(get:{model.automaticChecks},set:{model.setAutomaticChecks($0)}))
                .disabled(!model.available || model.flowActive || model.pendingVersion != nil || model.sessionBusy)
            Toggle("Automatically install updates when I quit",isOn:Binding(get:{model.automaticInstall},set:{model.setAutomaticInstall($0)}))
                .disabled(!model.available || model.flowActive || model.pendingVersion != nil || model.sessionBusy)
            Text("Optional. Verified updates wait for your normal quit; they never restart the viewer automatically or interrupt an active remote session.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Divider()
            Label(model.status,systemImage:model.pendingVersion == nil ? "checkmark.shield" : "arrow.down.circle.fill").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {Spacer();Button(model.pendingVersion == nil ? "Check for Updates…" : "Install and Restart…"){model.check()}.buttonStyle(.borderedProminent).disabled(!model.available || model.flowActive || model.sessionBusy)}
            Text("Updates are cryptographically signed. macOS may still ask you to approve Command–Tab access after an ad-hoc signed update.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(24).frame(width:480).background(Color(nsColor:.windowBackgroundColor))
    }
}
