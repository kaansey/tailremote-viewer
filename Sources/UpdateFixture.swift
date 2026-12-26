// SPDX-License-Identifier: AGPL-3.0
import AppKit
import SwiftUI

extension App {
    func softwareUpdateFixture(folder:URL) throws {
        UpdatePolicy.fixture()
        let model=ViewerUpdates(app:self,fixtureMode:true)
        softwareUpdates=model
        for selector in ["feedURLStringForUpdater:","updater:mayPerformUpdateCheck:error:","updater:shouldProceedWithUpdate:updateCheck:error:","updater:willInstallUpdateOnQuit:immediateInstallationBlock:","updater:didFinishUpdateCycleForUpdateCheck:error:","updater:didAbortWithError:"] {
            precondition(model.responds(to:NSSelectorFromString(selector)),"Missing Sparkle delegate \(selector)")
        }
        precondition(!model.automaticChecks && !model.automaticInstall)
        precondition(settingsMenu().item(withTitle:"Check for Updates…") != nil)
        precondition(settingsMenu().item(withTitle:"Software Update Settings…") != nil)
        precondition(NSApp.mainMenu?.items.first?.submenu?.item(withTitle:"Check for Updates…") != nil)
        precondition(!model.blocksConnection && !model.sessionBusy)
        model.setAutomaticInstall(true)
        precondition(model.automaticInstall && model.automaticChecks)
        model.setAutomaticChecks(false)
        precondition(!model.automaticChecks && !model.automaticInstall)
        // A reserved synthetic session represents connecting/connected/cleanup.
        // No peer or transport is created, and no real device is loaded.
        let synthetic=try Device(name:"Isolated update fixture",origin:"fixture.example.ts.net:7443").normalized()
        guard let child=reserve(synthetic),let key=sessionHost(synthetic) else{fatalError("Unable to reserve synthetic session")}
        precondition(model.sessionBusy && children[key] === child)
        model.setAutomaticInstall(true)
        precondition(!model.automaticInstall && !model.automaticChecks)
        children.removeValue(forKey:key);dashboard.openSessions[key]=nil
        precondition(!model.sessionBusy)
        let view=NSHostingView(rootView:UpdatePreferencesView(model:model))
        view.frame=NSRect(x:0,y:0,width:480,height:390)
        view.layoutSubtreeIfNeeded()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        guard let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else{fatalError("Update settings bitmap unavailable")}
        view.cacheDisplay(in:view.bounds,to:rep)
        guard let png=rep.representation(using:.png,properties:[:]) else{fatalError("Update settings PNG unavailable")}
        try png.write(to:folder.appendingPathComponent("update-settings.png"))
        print("Software Update fixture: default off, explicit automatic setting toggles, active-session veto, native menu placement and offscreen settings view verified. No update network request.")
    }
}
