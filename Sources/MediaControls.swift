// SPDX-License-Identifier: AGPL-3.0
import AppKit

extension Dashboard {
    // Update exactly the connected device only after the sender acknowledges
    // the new mode. Preserve the currently selected device and other settings.
    func persistMode(deviceID:UUID, mode:StreamMode) throws {
        var next=library
        guard let i=next.devices.firstIndex(where:{ $0.id == deviceID })
        else { throw ViewerError("Saved device no longer exists") }
        next.devices[i].streamMode=mode
        try commit(next)
    }
}

extension App {
    var viewerHz:Int { win.screen?.maximumFramesPerSecond ?? 60 }

    // Sample on the existing session timer so dragging a window across a
    // screen boundary does not flood the host. No request on steady ticks.
    func refreshAutomaticFPS(_ r:Receiver) {
        guard !smoke, readySent, r.device.frameRate == .automatic, r.streamMode == .maxxing,
              let current=r.streamTarget, let hz=win.screen?.maximumFramesPerSecond, hz>0,
              !win.isMiniaturized, modeTask == nil, audioTask == nil, !displayOperationRestricted,
              displayPanel?.pop.isShown != true, r.ready else { return }
        guard let next=current.automaticChange(for:r.device,viewerHz:hz,
                                                requestUncertain:failedAutomaticFPS != nil) else { return }
        modeTask=Task { [weak self,weak r] in
            guard let self,let r,self.peer === r else { return }
            do {
                try await r.updateStreamMode(current.mode,viewerHz:hz)
                guard self.peer === r else { return }
                self.failedAutomaticFPS=nil
            } catch {
                guard self.peer === r else { return }
                // A failed POST may have reached the host. Don't loop on it.
                self.failedAutomaticFPS=next
            }
            self.modeTask=nil
            self.updateMediaControls()
        }
        updateMediaControls()
    }

    var displayOperationRestricted:Bool { displayPanel?.busy == true || displayPanel?.uncertainDisplay == true }
    func configureMediaControls() {
        soundButton.imagePosition = .imageOnly
        soundButton.toolTip = "Remote sound muted. Click to request receive-only sound."
        soundButton.setAccessibilityLabel("Remote sound")
        soundButton.setAccessibilityValue("Muted")
        soundButton.isEnabled=false
        soundButton.widthAnchor.constraint(greaterThanOrEqualToConstant:34).isActive=true
        modeButton.image=NSImage(systemSymbolName:"gauge.with.dots.needle.67percent",accessibilityDescription:nil)
        modeButton.imagePosition = .imageLeft
        modeButton.toolTip="Stream mode"
        modeButton.setAccessibilityLabel("Stream mode")
        modeButton.isEnabled=false
        for button in [soundButton,modeButton] { button.configurePill() }
    }

    func updateMediaToolbarDensity() {
        let compact=(win.contentView?.bounds.width ?? win.frame.width) < 780
        // At narrow widths retain room for the connection status and explicit
        // mode label. File sending remains a native hit target with its icon,
        // full tooltip and accessibility label.
        bar.spacing=compact ? 5 : 7
        modeButton.image=compact ? nil : NSImage(systemSymbolName:"gauge.with.dots.needle.67percent",accessibilityDescription:nil)
        files.title=compact ? "" : (transferTask == nil ? "Files…" : "Transfer…")
        files.imagePosition=compact ? .imageOnly : .imageLeft
        files.setAccessibilityLabel(transferTask == nil ? "Send Files or Folders" : "File transfer")
    }

    func updateMediaControls() {
        let state=peer?.audioState ?? .muted
        let connected = !smoke && readySent && peer?.ready == true
        displaysButton.isEnabled = connected && displayPanel != nil && audioTask == nil && modeTask == nil
        renderMediaControls(audio:state,mode:peer?.streamMode ?? dashboard.current?.mode ?? .maxxing,
                            ready:connected)
    }

    // Shared by real windows and the offline appearance/behavior fixture.
    func renderMediaControls(audio:RemoteAudioState,mode:StreamMode,ready:Bool) {
        let icon:String
        var soundAllowed=ready && audioTask == nil && (audio == .enabled || (modeTask == nil && !displayOperationRestricted))
        switch audio {
        case .muted: icon="speaker.slash.fill"
        case .requesting: icon="speaker.wave.1"; soundAllowed=false
        case .enabled: icon="speaker.wave.2.fill"
        case .unavailable: icon="speaker.slash"; soundAllowed=false
        }
        soundButton.image=NSImage(systemSymbolName:icon,accessibilityDescription:nil)
        soundButton.emphasized=audio == .enabled
        soundButton.isEnabled=soundAllowed
        soundButton.setAccessibilityValue(audio.title)
        switch audio {
        case .muted: soundButton.toolTip="Unmute remote sound (receive only)"
        case .requesting: soundButton.toolTip="Requesting audio from the host"
        case .enabled: soundButton.toolTip="Mute remote sound. Does not use your microphone."
        case .unavailable(let reason): soundButton.toolTip=reason
        }
        if !ready { soundButton.toolTip="Remote sound unavailable until the session is connected" }
        modeButton.title=modeTask == nil ? mode.title : "Applying…"
        modeButton.setAccessibilityValue(mode.title)
        modeButton.emphasized=mode == .dataSaver
        let rate=peer?.device.frameRate == .automatic ? "Automatic FPS" : "saved frame-rate ceiling"
        modeButton.toolTip=mode == .dataSaver ? "Data Saver · up to 30 fps, 3 Mbps cap" : "Maxxing · \(rate), automatic bitrate"
        if failedAutomaticFPS != nil { modeButton.toolTip=(modeButton.toolTip ?? "")+" · Could not confirm the frame rate. Choose a mode again, switch displays or reconnect to retry." }
        if let modeError { modeButton.toolTip=(modeButton.toolTip ?? "Stream mode")+" · "+modeError }
        modeButton.isEnabled=ready && modeTask == nil && audioTask == nil && !displayOperationRestricted
    }

    @objc func toggleSound() {
        guard !smoke,readySent,let r=peer,r.ready,audioTask == nil else { return }
        if case .unavailable = r.audioState { return }
        let enable=r.audioState != .enabled
        // Local mute is always available, even after an uncertain display switch.
        guard !enable || (modeTask == nil && !displayOperationRestricted) else { return }
        soundButton.isEnabled=false
        audioTask=Task { [weak self,weak r] in
            guard let self,let r else { return }
            await r.setRemoteSound(enable)
            guard self.peer === r else { return }
            self.audioTask=nil
            self.updateMediaControls()
        }
        updateMediaControls()
    }

    @objc func showStreamModes() {
        guard !displayOperationRestricted,!smoke,readySent,let r=peer,r.ready,modeTask == nil,audioTask == nil else { return }
        // Local menu navigation must never be forwarded to the remote host.
        disarm()
        let menu=NSMenu(title:"Stream mode")
        for mode in StreamMode.allCases {
            let item=menu.addItem(withTitle:mode.title,action:#selector(selectStreamMode(_:)),keyEquivalent:"")
            item.target=self
            item.representedObject=mode.rawValue
            item.state=r.streamMode == mode ? .on : .off
            item.toolTip=mode == .dataSaver ? "30 fps; limit video bitrate to 3 Mbps" : "Use Automatic FPS or your saved limit and automatic bitrate"
        }
        menu.addItem(.separator())
        menu.addItem(withTitle:"Keeps the remote desktop resolution unchanged",action:nil,keyEquivalent:"").isEnabled=false
        menu.popUp(positioning:nil,at:NSPoint(x:modeButton.bounds.minX,y:modeButton.bounds.maxY),in:modeButton)
    }

    @objc func selectStreamMode(_ item:NSMenuItem) {
        guard let raw=item.representedObject as? String,let mode=StreamMode(rawValue:raw),
              !displayOperationRestricted,!smoke,readySent,let r=peer,r.ready,modeTask == nil,audioTask == nil,
              mode != r.streamMode || failedAutomaticFPS != nil else { return }
        let modeChanged=mode != r.streamMode
        let forceFPS=failedAutomaticFPS != nil
        modeError=nil
        modeTask=Task { [weak self,weak r] in
            guard let self,let r else { return }
            do {
                try await r.updateStreamMode(mode,viewerHz:self.viewerHz,forceFPS:forceFPS)
                guard self.peer === r else { return }
                self.failedAutomaticFPS=nil
                // Root Library owns persistence; the child session's copy is
                // read-only except this acknowledged update.
                if modeChanged {
                    try self.coordinator.dashboard.persistMode(deviceID:r.device.id,mode:mode)
                    if self.isChildSession { try self.dashboard.persistMode(deviceID:r.device.id,mode:mode) }
                }
            } catch {
                if self.peer === r && !Task.isCancelled {
                    self.modeError=error.localizedDescription
                    let info=NSAlert()
                    info.messageText=r.streamMode == mode ? "Stream mode applied, but preference was not saved" : "Unable to change stream mode"
                    info.informativeText=error.localizedDescription
                    if self.win.attachedSheet == nil { info.beginSheetModal(for:self.win,completionHandler:nil) }
                }
            }
            guard self.peer === r else { return }
            self.modeTask=nil
            self.updateMediaControls()
        }
        updateMediaControls()
    }
}
