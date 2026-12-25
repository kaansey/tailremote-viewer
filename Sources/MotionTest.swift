// SPDX-License-Identifier: AGPL-3.0
// Local diagnostic. No capture, host, user events, network or file-based media.
import AppKit
import VideoToolbox
import WebRTC

private final class SampleList: @unchecked Sendable {
    let lock = NSLock()
    var frames = [Data]()
    var failure = false
    func accept(_ sample: CMSampleBuffer?, hevc:Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard let sample, let desc = CMSampleBufferGetFormatDescription(sample),
              let block = CMSampleBufferGetDataBuffer(sample) else { failure = true; return }
        var result = Data()
        let prefix: [UInt8] = [0,0,0,1]
        if frames.isEmpty {
            for index in 0..<(hevc ? 3 : 2) {
                var addr: UnsafePointer<UInt8>?
                var length = 0
                var header:Int32 = 0
                let rc = hevc ?
                CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(desc, parameterSetIndex:index, parameterSetPointerOut:&addr, parameterSetSizeOut:&length, parameterSetCountOut:nil, nalUnitHeaderLengthOut:&header) :
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(desc, parameterSetIndex:index, parameterSetPointerOut:&addr, parameterSetSizeOut:&length, parameterSetCountOut:nil, nalUnitHeaderLengthOut:&header)
                guard rc == 0, let addr, header == 4 else { failure = true; return }
                result.append(contentsOf:prefix)
                result.append(addr,count:length)
            }
        }
        let length = CMBlockBufferGetDataLength(block)
        var bytes = [UInt8](repeating:0,count:length)
        guard CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:length,destination:&bytes) == 0 else { failure = true; return }
        var pos = 0
        while pos+4 <= length {
            let count = bytes[pos..<pos+4].reduce(0) { ($0<<8) | Int($1) }
            pos += 4
            guard count > 0, pos+count <= length else { failure = true; return }
            result.append(contentsOf:prefix)
            result.append(contentsOf:bytes[pos..<pos+count])
            pos += count
        }
        frames.append(result)
    }
}

private func generateMotion(hevc:Bool) throws -> [Data] {
    var vt:VTCompressionSession?
    let type = hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
    let attr = [kCVPixelBufferPixelFormatTypeKey:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange] as CFDictionary
    let rc = VTCompressionSessionCreate(allocator:nil,width:1920,height:1080,codecType:type,
        encoderSpecification:nil,imageBufferAttributes:attr,compressedDataAllocator:nil,outputCallback:nil,
        refcon:nil,compressionSessionOut:&vt)
    guard rc == 0, let vt else { throw ViewerError("Cannot create local encoder") }
    defer { VTCompressionSessionInvalidate(vt) }
    try set(vt,kVTCompressionPropertyKey_RealTime,kCFBooleanTrue)
    try set(vt,kVTCompressionPropertyKey_AllowFrameReordering,kCFBooleanFalse)
    try set(vt,kVTCompressionPropertyKey_ExpectedFrameRate,60 as NSNumber)
    try set(vt,kVTCompressionPropertyKey_AverageBitRate,12_000_000 as NSNumber)
    guard VTCompressionSessionPrepareToEncodeFrames(vt) == 0,
          let pool = VTCompressionSessionGetPixelBufferPool(vt) else { throw ViewerError("No encoder pool") }
    let list = SampleList()
    for i in 0..<120 {
        try autoreleasepool {
            var raw: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil,pool,&raw) == 0, let pixel = raw else { throw ViewerError("Cannot allocate frame") }
            CVPixelBufferLockBaseAddress(pixel,[])
            let yp = CVPixelBufferGetBaseAddressOfPlane(pixel,0)!
            let stride = CVPixelBufferGetBytesPerRowOfPlane(pixel,0)
            let uv = CVPixelBufferGetBaseAddressOfPlane(pixel,1)!
            memset(uv,128,CVPixelBufferGetBytesPerRowOfPlane(pixel,1)*540)
            // Every image has a different horizontal position, and scrolling rows.
            for y in 0..<1080 {
                let row = yp.advanced(by:y*stride)
                let shift = (y+i*5)%144
                memset(row, shift < 71 ? 40 : 53,1920)
                if shift > 12 && shift < 16 { memset(row.advanced(by:90),110,1740) }
                memset(row.advanced(by:i*16),225,16)
            }
            CVPixelBufferUnlockBaseAddress(pixel,[])
            let status = VTCompressionSessionEncodeFrame(vt,imageBuffer:pixel,presentationTimeStamp:CMTime(value:Int64(i),timescale:60),
                duration:CMTime(value:1,timescale:60),frameProperties:nil,infoFlagsOut:nil) { status,_,sample in
                    list.accept(status == 0 ? sample : nil,hevc:hevc)
                }
            if status != 0 { throw ViewerError("Local encode failed") }
        }
        if i % 12 == 11 { VTCompressionSessionCompleteFrames(vt,untilPresentationTimeStamp:.invalid) }
    }
    guard !list.failure && list.frames.count == 120 else { throw ViewerError("Local movie incomplete") }
    return list.frames
}

private func set(_ vt: VTCompressionSession,_ key:CFString,_ value:CFTypeRef) throws {
    guard VTSessionSetProperty(vt,key:key,value:value) == noErr else { throw ViewerError("Encoder option failed") }
}

@MainActor func motionTest(screen:Screen, status:NSTextField, hevc:Bool) {
    let sink = Mailbox()
    sink.display = { [weak screen] frame in screen?.show(frame) }
    let codec = hevc ? "HEVC" : "H.264"
    status.stringValue = "Local 1080p60 · Preparing \(codec) test"
    print("LOCAL benchmark · \(codec) · 1920x1080 · screen max \(screen.window?.screen?.maximumFramesPerSecond ?? 0) Hz")
    DispatchQueue.global(qos:.userInitiated).async {
        do {
            let frames = try generateMotion(hevc:hevc)
            let decoder = HardwareDecoder(hevc:hevc)
            decoder.setCallback { frame in sink.renderFrame(frame) }
            var costs = [Double]()
            let start = CACurrentMediaTime()+0.1
            for index in 0..<420 {
                let deadline = start+Double(index)/60.0
                let wait = deadline-CACurrentMediaTime()
                if wait > 0 { Thread.sleep(forTimeInterval:wait) }
                if index % 60 == 0 {
                    DispatchQueue.main.async {
                        print("sample \(index/60) time=\(CACurrentMediaTime()-start) decoded=\(sink.decoded) submitted=\(screen.rendered) presented=\(screen.presented) visible=\(screen.window?.occlusionState.contains(.visible) == true)")
                        status.stringValue = "Local 1080p60 · \(codec) · \(index/60+1) of 7 seconds"
                    }
                }
                let s = CACurrentMediaTime()
                let image = RTCEncodedImage()
                image.timeStamp = UInt32(index*1500)
                image.buffer = frames[index%120]
                if decoder.decode(image, missingFrames:false, codecSpecificInfo:nil,renderTimeMs:0) != 0 { throw ViewerError("Local decode failed") }
                if index >= 60 { costs.append(1000*(CACurrentMediaTime()-s)) }
            }
            _ = decoder.release()
            costs.sort()
            print(String(format:"Decode call median %.3f ms · p95 %.3f ms",costs[180],costs[342]))
            DispatchQueue.main.asyncAfter(deadline:.now()+0.15) {
                print("final decoded=\(sink.decoded) submitted=\(screen.rendered) presented=\(screen.presented) of 420")
                NSApp.terminate(nil)
            }
        } catch {
            print(error.localizedDescription)
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
