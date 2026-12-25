// SPDX-License-Identifier: AGPL-3.0
// Adapted from LewisOrton/TailRemote v2.4.0 BlackBoxReceiverMedia.swift.
// Require hardware HEVC/H.264 and limit advertised formats to the host codecs.
import Foundation
import VideoToolbox
import WebRTC

final class HardwareDecoder: NSObject, RTCVideoDecoder {
    private let hevc: Bool
    init(hevc: Bool) { self.hevc = hevc; super.init() }
    private var callback: RTCVideoDecoderCallback?
    private var formatDescription: CMVideoFormatDescription?
    private var session: VTDecompressionSession?
    private var vps: Data?
    private var sps: Data?
    private var pps: Data?

    func setCallback(_ callback: @escaping RTCVideoDecoderCallback) {
        self.callback = callback
    }

    func startDecode(withNumberOfCores numberOfCores: Int32) -> Int {
        0
    }

    func release() -> Int {
        if let session {
            VTDecompressionSessionWaitForAsynchronousFrames(session)
            VTDecompressionSessionInvalidate(session)
        }
        session = nil
        formatDescription = nil
        vps = nil
        sps = nil
        pps = nil
        return 0
    }

    func implementationName() -> String {
        hevc ? "VideoToolbox HEVC Decoder" : "VideoToolbox H264 Decoder"
    }

    func decode(_ encodedImage: RTCEncodedImage, missingFrames: Bool, codecSpecificInfo info: RTCCodecSpecificInfo?, renderTimeMs: Int64) -> Int {
        let source = encodedImage.buffer
        let nalUnits = Self.splitAnnexB(source)
        guard !nalUnits.isEmpty else { return 0 }
        var paramSetsChanged = false
        var vclUnits: [Range<Int>] = []
        var totalLen = 0
        for span in nalUnits {
            let byte = source[source.startIndex + span.lowerBound]
            let type = hevc ? (byte >> 1) & 63 : byte & 31
            if (hevc && type <= 31) || (!hevc && (1...5).contains(type)) {
                vclUnits.append(span)
                totalLen += span.count + 4
                continue
            }
            guard hevc ? (32...34).contains(type) : (7...8).contains(type) else { continue }
            let nal = source.subdata(in:(source.startIndex+span.lowerBound)..<(source.startIndex+span.upperBound))
            switch type {
            case 32:
                if vps != nal { vps = nal; paramSetsChanged = true }
            case 33,7:
                if sps != nal { sps = nal; paramSetsChanged = true }
            case 34,8:
                if pps != nal { pps = nal; paramSetsChanged = true }
            default: break
            }
        }

        if paramSetsChanged || session == nil {
            guard let sps, let pps, !hevc || vps != nil else { return 0 }
            if !configureSession(sps: sps, pps: pps) {
                return -1
            }
        }

        guard let session, let formatDescription, !vclUnits.isEmpty else { return 0 }

        // Pack length-prefixed slices straight into the CoreMedia allocation.
        var blockBuffer: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: totalLen,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: totalLen,
            flags: 0,
            blockBufferOut: &blockBuffer
        ) == kCMBlockBufferNoErr, let blockBuffer else { return -1 }

        guard CMBlockBufferAssureBlockMemory(blockBuffer) == noErr else { return -1 }
        var target:UnsafeMutablePointer<Int8>?
        var count = 0
        guard CMBlockBufferGetDataPointer(blockBuffer, atOffset:0, lengthAtOffsetOut:&count,
            totalLengthOut:nil, dataPointerOut:&target) == noErr, let target, count >= totalLen else { return -1 }
        source.withUnsafeBytes { raw in
            var out = UnsafeMutableRawPointer(target)
            for span in vclUnits {
                var size = UInt32(span.count).bigEndian
                withUnsafeBytes(of:&size) { out.copyMemory(from:$0.baseAddress!,byteCount:4) }
                out += 4
                out.copyMemory(from:raw.baseAddress! + span.lowerBound, byteCount:span.count)
                out += span.count
            }
        }

        var sampleBuffer: CMSampleBuffer?
        var sampleSize = totalLen
        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMTime(value: Int64(encodedImage.timeStamp), timescale: 90_000),
            decodeTimeStamp: .invalid
        )
        guard CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sampleBuffer else { return -1 }

        let rtpTimestamp = Int32(bitPattern: encodedImage.timeStamp)
        let timestampNs = Int64(encodedImage.timeStamp) * 1_000_000 / 90
        let cb = callback
        var flagsOut = VTDecodeInfoFlags()
        let status = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: [],
            infoFlagsOut: &flagsOut
        ) { status, _, imageBuffer, _, _ in
            guard status == noErr, let imageBuffer, let cb else {
                if status != noErr {
                    NSLog("HardwareDecoder callback error: %d", status)
                }
                return
            }
            let frame = RTCVideoFrame(
                buffer: RTCCVPixelBuffer(pixelBuffer: imageBuffer),
                rotation: ._0,
                timeStampNs: timestampNs
            )
            frame.timeStamp = rtpTimestamp
            cb(frame)
        }
        if status != noErr {
            NSLog("HardwareDecoder decode error: %d", status)
        }
        return status == noErr ? 0 : -1
    }

    private func configureSession(sps: Data, pps: Data) -> Bool {
        if let old = session {
            VTDecompressionSessionInvalidate(old)
            session = nil
        }
        var formatDesc: CMVideoFormatDescription?
        let status: OSStatus = sps.withUnsafeBytes { sp in
            pps.withUnsafeBytes { pp in
                let s = sp.bindMemory(to: UInt8.self).baseAddress!
                let p = pp.bindMemory(to: UInt8.self).baseAddress!
                if let vps {
                    return vps.withUnsafeBytes { vp in
                        let v = vp.bindMemory(to: UInt8.self).baseAddress!
                        return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                            allocator: kCFAllocatorDefault, parameterSetCount: 3,
                            parameterSetPointers: [v,s,p], parameterSetSizes: [vp.count,sp.count,pp.count],
                            nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &formatDesc)
                    }
                }
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2,
                    parameterSetPointers: [s,p], parameterSetSizes: [sp.count,pp.count],
                    nalUnitHeaderLength: 4, formatDescriptionOut: &formatDesc)
            }
        }
        guard status == noErr, let formatDesc else { return false }
        let destAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        var newSession: VTDecompressionSession?
        let createStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDesc,
            decoderSpecification: [kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: true] as CFDictionary,
            imageBufferAttributes: destAttrs as CFDictionary,
            outputCallback: nil,
            decompressionSessionOut: &newSession
        )
        guard createStatus == noErr, let newSession else { return false }
        _ = VTSessionSetProperty(newSession, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        var hardware: Unmanaged<CFTypeRef>?
        VTSessionCopyProperty(newSession, key:kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
                              allocator:kCFAllocatorDefault, valueOut:&hardware)
        print(implementationName(), "hardware active:", (hardware?.takeRetainedValue() as? Bool) == true)
        self.formatDescription = formatDesc
        self.session = newSession
        return true
    }

    // Offsets keep the source storage alive through packing without slice copies.
    static func splitAnnexB(_ data:Data) -> [Range<Int>] {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress, raw.count >= 4 else { return [] }
            var ranges = [Range<Int>]()
            var next = 2
            var start:Int?
            while next < raw.count, let found = memchr(base+next,1,raw.count-next) {
                let i = base.distance(to:UnsafeRawPointer(found))
                next = i+1
                guard raw[i-1] == 0 && raw[i-2] == 0 else { continue }
                let end = (i >= 3 && raw[i-3] == 0) ? i-3 : i-2
                if let start, start < end { ranges.append(start..<end) }
                start = next
            }
            if let start, start < raw.count { ranges.append(start..<raw.count) }
            return ranges
        }
    }

}

final class ReceiverVideoDecoderFactory: NSObject, RTCVideoDecoderFactory {
    private let base = RTCDefaultVideoDecoderFactory()

    func createDecoder(_ info: RTCVideoCodecInfo) -> RTCVideoDecoder? {
        switch info.name.uppercased() {
        case "H265": return HardwareDecoder(hevc:true)
        case "H264": return HardwareDecoder(hevc:false)
        default: return nil
        }
    }

    func supportedCodecs() -> [RTCVideoCodecInfo] {
        var codecs = base.supportedCodecs().filter { $0.name.uppercased() == "H264" }
        let highProfile = RTCVideoCodecInfo(name: "H264", parameters: [
            "profile-level-id": "640034",
            "packetization-mode": "1",
            "level-asymmetry-allowed": "1"
        ])
        if !codecs.contains(where: {
            $0.name.uppercased() == "H264" &&
            $0.parameters["profile-level-id"]?.lowercased() == "640034" &&
            $0.parameters["packetization-mode"] == "1"
        }) {
            codecs.insert(highProfile, at: 0)
        }
        if VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) {
            codecs.append(RTCVideoCodecInfo(name: "H265", parameters: [
                "profile-id": "1",
                "level-id": "156",
                "tier-flag": "0",
                "tx-mode": "SRST"
            ]))
        }
        return codecs
    }
}
