// SPDX-License-Identifier: AGPL-3.0
// Output-only CoreAudio adapter for the WebRTC M158 custom ADM interface.
// It never creates an input AudioQueue, microphone device, or local media track.
import Foundation
import AudioToolbox
import RTCAudioDeviceSupport
import Darwin

final class PlaybackOnlyAudioDevice: NSObject, RTCAudioDevice {
    let deviceInputSampleRate = 48_000.0
    let deviceOutputSampleRate = 48_000.0
    let inputNumberOfChannels = 2
    let outputNumberOfChannels = 2
    let inputIOBufferDuration = 0.01
    let outputIOBufferDuration = 0.01
    let inputLatency = 0.0
    let outputLatency = 0.030

    private let lock = NSLock()
    private var delegate: RTCAudioDeviceDelegate?
    private var output: AudioQueueRef?
    private var generation: UInt64 = 0
    private var failed = false
    private static let frames: UInt32 = 480
    private static let bufferBytes: UInt32 = frames * 2 * 2

    var isInitialized:Bool { lock.withLock { delegate != nil } }
    var isPlayoutInitialized:Bool { isInitialized }
    var isPlaying:Bool { lock.withLock { output != nil } }
    var hasOutputFailure:Bool { lock.withLock { failed } }
    var isRecordingInitialized:Bool { false }
    var isRecording:Bool { false }
    func initializeRecording() -> Bool { false }
    func startRecording() -> Bool { false }
    func stopRecording() -> Bool { true }

    func initialize(with delegate:RTCAudioDeviceDelegate) -> Bool {
        lock.withLock { self.delegate=delegate; failed=false }
        return true
    }
    func terminateDevice() -> Bool {
        _=stopPlayout()
        lock.withLock { delegate=nil }
        return true
    }
    func initializePlayout() -> Bool { isInitialized }

    func startPlayout() -> Bool {
        if isPlaying { return true }
        guard isInitialized else { return false }
        var format=AudioStreamBasicDescription(
            mSampleRate:deviceOutputSampleRate,mFormatID:kAudioFormatLinearPCM,
            mFormatFlags:kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket:4,mFramesPerPacket:1,mBytesPerFrame:4,mChannelsPerFrame:2,mBitsPerChannel:16,mReserved:0)
        var newQueue: AudioQueueRef?
        let status=AudioQueueNewOutput(&format,{ context,queue,buffer in
            guard let context else { return }
            Unmanaged<PlaybackOnlyAudioDevice>.fromOpaque(context).takeUnretainedValue().returned(queue,buffer)
        },Unmanaged.passUnretained(self).toOpaque(),nil,nil,0,&newQueue)
        guard status == noErr, let q=newQueue else { lock.withLock { failed=true }; return false }
        // Three 10ms buffers. Prime with silence; decoded samples are filled
        // from the native ADM only when the output device returns a buffer.
        for _ in 0..<3 {
            var next:AudioQueueBufferRef?
            guard AudioQueueAllocateBuffer(q,Self.bufferBytes,&next) == noErr, let next else {
                AudioQueueDispose(q,true); lock.withLock { failed=true }; return false
            }
            memset(next.pointee.mAudioData,0,Int(Self.bufferBytes))
            next.pointee.mAudioDataByteSize=Self.bufferBytes
            guard AudioQueueEnqueueBuffer(q,next,0,nil) == noErr else {
                AudioQueueDispose(q,true); lock.withLock { failed=true }; return false
            }
        }
        lock.withLock { generation &+= 1; output=q; failed=false }
        guard AudioQueueStart(q,nil) == noErr else {
            _=stopPlayout()
            lock.withLock { failed=true }
            return false
        }
        return true
    }

    private func returned(_ queue:AudioQueueRef,_ buffer:AudioQueueBufferRef) {
        let snapshot: (RTCAudioDeviceDelegate,UInt64)? = lock.withLock {
            guard output == queue, let delegate else { return nil }
            return (delegate,generation)
        }
        guard let (native,epoch)=snapshot else { return }
        // WebRTC's ADM callback must be invoked on a consistent native thread.
        // Never block the CoreAudio callback waiting for that worker.
        native.dispatchAsync { [weak self] in
            guard let self else { return }
            guard self.lock.withLock({ self.output == queue && self.generation == epoch }) else { return }
            // The native callback may ask about device parameters, so don't
            // hold our state lock across it. Scratch remains valid even if the
            // output queue is stopped while the worker is obtaining samples.
            var flags=AudioUnitRenderActionFlags()
            var stamp=AudioTimeStamp()
            stamp.mHostTime=mach_absolute_time()
            stamp.mFlags = .hostTimeValid
            var scratch=[Int16](repeating:0,count:Int(Self.frames)*2)
            let result=scratch.withUnsafeMutableBytes { raw -> OSStatus in
                var list=AudioBufferList(mNumberBuffers:1,
                    mBuffers:AudioBuffer(mNumberChannels:2,mDataByteSize:Self.bufferBytes,mData:raw.baseAddress))
                return native.getPlayoutData(&flags,&stamp,0,Self.frames,&list)
            }
            self.lock.withLock {
                // Buffer/queue storage can already have been freed after stop.
                guard self.output == queue, self.generation == epoch else { return }
                if result == noErr {
                    _ = scratch.withUnsafeBytes { raw in
                        memcpy(buffer.pointee.mAudioData,raw.baseAddress!,Int(Self.bufferBytes))
                    }
                } else { memset(buffer.pointee.mAudioData,0,Int(Self.bufferBytes)) }
                buffer.pointee.mAudioDataByteSize=Self.bufferBytes
                if AudioQueueEnqueueBuffer(queue,buffer,0,nil) != noErr { self.failed=true }
            }
        }
    }

    func stopPlayout() -> Bool {
        let queue:AudioQueueRef?=lock.withLock {
            generation &+= 1
            let q=output
            output=nil
            return q
        }
        if let queue {
            AudioQueueStop(queue,true)
            AudioQueueDispose(queue,true)
        }
        return true
    }
}
