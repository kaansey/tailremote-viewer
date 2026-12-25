// SPDX-License-Identifier: AGPL-3.0
import AppKit

extension App {
    // All candidate metadata below comes from the same shipping model's
    // isolated example fixture. No HTTP, DNS, mDNS, ICE or remote input.
    func discoveryNativeFixture() throws {
        let board=Dashboard()
        board.load(at:nil,probe:false)
        precondition(board.addingDevice && !board.isEditing && !board.searchOnAdd && board.current==nil)
        board.manualAdd("mac.example.ts.net:7443")
        precondition(!board.addingDevice && board.isEditing && board.draft.origin=="mac.example.ts.net:7443")
        board.beginAdd(search:true)
        precondition(board.addingDevice && board.searchOnAdd && !board.isEditing)
        let model=DiscoveryModel()
        model.start(saved:[],demo:true)
        precondition(!model.searching && model.devices.count==3 && model.nearby.count==1)
        precondition(model.devices.contains{$0.osTitle=="Linux"} && model.devices.contains{$0.osTitle=="macOS"} && model.devices.contains{$0.osTitle=="Windows"})
        let offered=model.devices.first!
        try board.store(offered.device,probe:false)
        precondition(board.current?.origin==offered.endpoint.origin && board.current?.name==offered.name && !board.addingDevice && !board.isEditing && !board.loading)
        precondition((try? board.store(offered.device,probe:false))==nil)
        precondition(board.library.devices.count==1 && board.openSessions.isEmpty && board.launch==nil)
        model.check(model.nearby.first!)
        precondition(!model.searching && model.notice?.contains("No host is contacted")==true)
        model.stop()
        board.beginAdd(search:true)
        board.editing=nil
        precondition(!board.addingDevice && board.current?.origin==offered.id && board.openSessions.isEmpty)
        print("PASS native discovery picker state, offline demo, explicit checked-host gate, verified save and duplicate rejection, manual fallback, cancel/back, no connection or input")
    }
    func discoveryProof(folder:URL) async throws {
        try discoveryNativeFixture()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        dashboard.cancelLookup()
        // Example addresses only, no access to the actual profile library.
        let saved=try Device(name:"Studio Workstation",origin:"studio.example.ts.net:7443").normalized()
        dashboard.library=Library(devices:[saved],selected:saved.id)
        dashboard.discoveryDemo=true
        dashboard.beginAdd(search:true)
        precondition(peer==nil && children.isEmpty)
        showWelcome(true)
        for (name,width,height,appearance) in [
            ("Add-Device-Dark",940.0,905.0,NSAppearance.Name.darkAqua),
            ("Add-Device-Light",940.0,905.0,NSAppearance.Name.aqua),
            ("Add-Device-Compact",680.0,520.0,NSAppearance.Name.darkAqua)
        ] {
            NSApp.appearance=NSAppearance(named:appearance)
            win.appearance=NSAppearance(named:appearance)
            win.setContentSize(NSSize(width:width,height:height))
            let view=win.contentView!
            for _ in 0..<8 {view.layoutSubtreeIfNeeded();try await Task.sleep(nanoseconds:70_000_000)}
            view.displayIfNeeded()
            let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
        }
        print("PASS Add Device native synthetic screenshots in compact, light and dark states; no network")
    }
}
