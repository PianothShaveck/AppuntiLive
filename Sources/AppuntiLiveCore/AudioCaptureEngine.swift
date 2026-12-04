import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation

public final class AudioCaptureEngine: @unchecked Sendable {
    private struct Samples: Sendable {
        let values: [Float]
        let channelCount: Int
        let frameCount: Int

        func value(channel: Int, frame: Int) -> Float {
            values[channel * frameCount + frame]
        }
    }

    private final class CaptureSession: @unchecked Sendable {
        let queue: DispatchQueue
        private let stateLock = NSLock()
        private var stopped = false
        private let onPCMFrame: @Sendable (Data, Float) -> Void
        private let onError: @Sendable (Error) -> Void
        private let resampleStep: Double
        private let gainSmoothing: Float

        // Processing state is confined to queue and discarded with the session.
        private var previousSample: Float?
        private var nextSampleOffset = 0.0
        private var samples = Data(capacity: 640)
        private var squareSum = 0.0
        private var smoothedLevel: Float = 0
        private var mixGain: Float?

        // Owned by the AUHAL callback thread during active capture.
        var audioUnit: AudioUnit?
        let channelCount: Int
        private var renderBufferCapacity: Int = 0
        private var channelStorage: [UnsafeMutablePointer<Float>] = []
        private var bufferListStorage: UnsafeMutableRawPointer?

        init(
            queue: DispatchQueue,
            sampleRate: Double,
            channelCount: Int,
            onPCMFrame: @escaping @Sendable (Data, Float) -> Void,
            onError: @escaping @Sendable (Error) -> Void
        ) {
            self.queue = queue
            self.channelCount = max(1, channelCount)
            self.onPCMFrame = onPCMFrame
            self.onError = onError
            resampleStep = sampleRate / 16_000
            gainSmoothing = Float(1 - exp(-1 / (0.005 * sampleRate)))
        }

        deinit {
            freeRenderBuffers()
        }

        func stop() {
            stateLock.withLock { stopped = true }
        }

        func isStopped() -> Bool {
            stateLock.withLock { stopped }
        }

        func reportError(_ error: Error) {
            let shouldReport = stateLock.withLock {
                if stopped { return false }
                stopped = true
                return true
            }
            if shouldReport {
                queue.async { [onError] in
                    onError(error)
                }
            }
        }

        func ensureRenderBuffers(frameCount: Int) -> UnsafeMutablePointer<AudioBufferList>? {
            let needed = max(frameCount, 2048)
            if needed > renderBufferCapacity || bufferListStorage == nil {
                freeRenderBuffers()
                renderBufferCapacity = needed
                channelStorage = (0..<channelCount).map { _ in
                    let ptr = UnsafeMutablePointer<Float>.allocate(capacity: needed)
                    ptr.initialize(repeating: 0, count: needed)
                    return ptr
                }
                let byteSize = MemoryLayout<AudioBufferList>.size + max(0, channelCount - 1) * MemoryLayout<AudioBuffer>.size
                let raw = UnsafeMutableRawPointer.allocate(
                    byteCount: byteSize,
                    alignment: MemoryLayout<AudioBufferList>.alignment
                )
                bufferListStorage = raw
            }

            guard let raw = bufferListStorage else { return nil }
            let ablPtr = raw.assumingMemoryBound(to: AudioBufferList.self)
            ablPtr.pointee.mNumberBuffers = UInt32(channelCount)
            let buffers = UnsafeMutableAudioBufferListPointer(ablPtr)
            let byteCount = UInt32(frameCount * MemoryLayout<Float>.size)
            for idx in 0..<channelCount {
                buffers[idx] = AudioBuffer(
                    mNumberChannels: 1,
                    mDataByteSize: byteCount,
                    mData: UnsafeMutableRawPointer(channelStorage[idx])
                )
            }
            return ablPtr
        }

        private func freeRenderBuffers() {
            for ptr in channelStorage {
                ptr.deallocate()
            }
            channelStorage.removeAll()
            bufferListStorage?.deallocate()
            bufferListStorage = nil
            renderBufferCapacity = 0
        }

        func handleRender(
            ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
            inTimeStamp: UnsafePointer<AudioTimeStamp>,
            inBusNumber: UInt32,
            inNumberFrames: UInt32
        ) -> OSStatus {
            guard !isStopped(), let audioUnit, inNumberFrames > 0 else { return noErr }
            let frameCount = Int(inNumberFrames)
            guard let ablPtr = ensureRenderBuffers(frameCount: frameCount) else { return kAudioUnitErr_FailedInitialization }

            let status = AudioUnitRender(audioUnit, ioActionFlags, inTimeStamp, inBusNumber, inNumberFrames, ablPtr)
            guard status == noErr else { return status }

            let channels = channelCount
            let values = Array<Float>(unsafeUninitializedCapacity: frameCount * channels) { dest, count in
                for ch in 0..<channels {
                    dest.baseAddress!.advanced(by: ch * frameCount)
                        .initialize(from: channelStorage[ch], count: frameCount)
                }
                count = frameCount * channels
            }
            let copied = Samples(values: values, channelCount: channels, frameCount: frameCount)
            queue.async { [weak self] in
                self?.process(copied)
            }
            return noErr
        }

        func process(_ input: Samples) {
            guard !isStopped() else { return }

            let activeChannels = (0..<input.channelCount).filter { channel in
                (0..<input.frameCount).contains { frame in
                    abs(input.value(channel: channel, frame: frame)) > 0.000_001
                }
            }
            let scale = 1 / Float(max(1, activeChannels.count))

            for frame in 0..<input.frameCount {
                let sum = activeChannels.reduce(Float.zero) { total, channel in
                    let sample = input.value(channel: channel, frame: frame)
                    return total + (sample.isFinite ? sample : 0)
                }
                let lastGain = mixGain ?? scale
                let gain = lastGain + (scale - lastGain) * gainSmoothing
                mixGain = gain
                let current = sum * gain
                if let previousSample {
                    while nextSampleOffset <= 1 {
                        let sample = previousSample + (current - previousSample) * Float(nextSampleOffset)
                        append(sample)
                        nextSampleOffset += resampleStep
                    }
                    nextSampleOffset -= 1
                } else {
                    append(current)
                    nextSampleOffset = resampleStep
                }
                previousSample = current
            }
        }

        private func append(_ sample: Float) {
            let clipped = min(1, max(-1, sample))
            var pcm = Int16(clamping: Int((clipped * 32_768).rounded())).littleEndian
            withUnsafeBytes(of: &pcm) { samples.append(contentsOf: $0) }
            squareSum += Double(clipped) * Double(clipped)
            guard samples.count == 640 else { return }

            let rms = sqrt(squareSum / 320)
            let decibels = 20 * log10(max(rms, 0.000_001))
            let normalized = Float(min(1, max(0, (decibels + 55) / 55)))
            smoothedLevel += (normalized - smoothedLevel) * 0.25
            let frame = samples
            samples = Data(capacity: 640)
            squareSum = 0
            if !isStopped() {
                onPCMFrame(frame, smoothedLevel)
            }
        }
    }

    private let lock = NSLock()
    private let processingQueue = DispatchQueue(label: "AppuntiLive.AudioProcessing", qos: .userInitiated)
    private var audioUnit: AudioUnit?
    private var activeDeviceID: AudioDeviceID?
    private var session: CaptureSession?
    private var sessionRef: Unmanaged<CaptureSession>?
    private var aliveListenerBlock: AudioObjectPropertyListenerBlock?

    public init() {}

    deinit {
        stop()
    }

    public static func requestMicrophonePermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }

    public func start(
        deviceID: UInt32?,
        onPCMFrame: @escaping @Sendable (Data, Float) -> Void,
        onError: @escaping @Sendable (Error) -> Void
    ) throws {
        try lock.withLock {
            stopEngine()

            let targetDeviceID: AudioDeviceID
            if let deviceID {
                targetDeviceID = deviceID
            } else if let defaultID = AudioDeviceManager.defaultInputDeviceID() {
                targetDeviceID = defaultID
            } else {
                throw AppuntiError.audioCaptureFailed("No audio input device available.")
            }

            var componentDesc = AudioComponentDescription(
                componentType: kAudioUnitType_Output,
                componentSubType: kAudioUnitSubType_HALOutput,
                componentManufacturer: kAudioUnitManufacturer_Apple,
                componentFlags: 0,
                componentFlagsMask: 0
            )
            guard let component = AudioComponentFindNext(nil, &componentDesc) else {
                throw AppuntiError.audioCaptureFailed("Audio HALOutput component unavailable.")
            }

            var unit: AudioUnit?
            var status = AudioComponentInstanceNew(component, &unit)
            guard status == noErr, let unit else {
                throw AppuntiError.audioCaptureFailed("Could not create audio unit (\(status)).")
            }

            do {
                // Enable input on bus 1, disable output on bus 0 (pure input capture, no output coupling).
                var enableInput: UInt32 = 1
                status = AudioUnitSetProperty(
                    unit,
                    kAudioOutputUnitProperty_EnableIO,
                    kAudioUnitScope_Input,
                    1,
                    &enableInput,
                    UInt32(MemoryLayout<UInt32>.size)
                )
                guard status == noErr else {
                    throw AppuntiError.audioCaptureFailed("Could not enable audio input (\(status)).")
                }

                var disableOutput: UInt32 = 0
                status = AudioUnitSetProperty(
                    unit,
                    kAudioOutputUnitProperty_EnableIO,
                    kAudioUnitScope_Output,
                    0,
                    &disableOutput,
                    UInt32(MemoryLayout<UInt32>.size)
                )
                guard status == noErr else {
                    throw AppuntiError.audioCaptureFailed("Could not configure input unit (\(status)).")
                }

                // Bind directly to the chosen CoreAudio device without modifying system defaults.
                var mutableDeviceID = targetDeviceID
                status = AudioUnitSetProperty(
                    unit,
                    kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global,
                    0,
                    &mutableDeviceID,
                    UInt32(MemoryLayout<AudioDeviceID>.size)
                )
                guard status == noErr else {
                    throw AppuntiError.audioCaptureFailed("Could not select audio device (\(status)).")
                }

                // Query device native input format on bus 1 input scope.
                var deviceFormat = AudioStreamBasicDescription()
                var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
                status = AudioUnitGetProperty(
                    unit,
                    kAudioUnitProperty_StreamFormat,
                    kAudioUnitScope_Input,
                    1,
                    &deviceFormat,
                    &formatSize
                )
                guard status == noErr, deviceFormat.mSampleRate.isFinite, deviceFormat.mSampleRate > 0, deviceFormat.mChannelsPerFrame > 0 else {
                    throw AppuntiError.audioCaptureFailed("Invalid audio device format (\(status)).")
                }

                let sampleRate = deviceFormat.mSampleRate
                let channels = Int(deviceFormat.mChannelsPerFrame)

                // Request non-interleaved Float32 at native sample rate and channel count on bus 1 output scope.
                var clientFormat = AudioStreamBasicDescription(
                    mSampleRate: sampleRate,
                    mFormatID: kAudioFormatLinearPCM,
                    mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                    mBytesPerPacket: UInt32(MemoryLayout<Float>.size),
                    mFramesPerPacket: 1,
                    mBytesPerFrame: UInt32(MemoryLayout<Float>.size),
                    mChannelsPerFrame: UInt32(channels),
                    mBitsPerChannel: UInt32(MemoryLayout<Float>.size * 8),
                    mReserved: 0
                )
                status = AudioUnitSetProperty(
                    unit,
                    kAudioUnitProperty_StreamFormat,
                    kAudioUnitScope_Output,
                    1,
                    &clientFormat,
                    UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
                )
                guard status == noErr else {
                    throw AppuntiError.audioCaptureFailed("Could not set capture stream format (\(status)).")
                }

                let session = CaptureSession(
                    queue: processingQueue,
                    sampleRate: sampleRate,
                    channelCount: channels,
                    onPCMFrame: onPCMFrame,
                    onError: onError
                )
                session.audioUnit = unit
                let retainedSession = Unmanaged.passRetained(session)

                var callbackStruct = AURenderCallbackStruct(
                    inputProc: { inRefCon, ioActionFlags, inTimeStamp, inBusNumber, inNumberFrames, _ in
                        let session = Unmanaged<CaptureSession>.fromOpaque(inRefCon).takeUnretainedValue()
                        return session.handleRender(
                            ioActionFlags: ioActionFlags,
                            inTimeStamp: inTimeStamp,
                            inBusNumber: inBusNumber,
                            inNumberFrames: inNumberFrames
                        )
                    },
                    inputProcRefCon: retainedSession.toOpaque()
                )
                status = AudioUnitSetProperty(
                    unit,
                    kAudioOutputUnitProperty_SetInputCallback,
                    kAudioUnitScope_Global,
                    0,
                    &callbackStruct,
                    UInt32(MemoryLayout<AURenderCallbackStruct>.size)
                )
                guard status == noErr else {
                    retainedSession.release()
                    throw AppuntiError.audioCaptureFailed("Could not register audio input callback (\(status)).")
                }

                status = AudioUnitInitialize(unit)
                guard status == noErr else {
                    retainedSession.release()
                    throw AppuntiError.audioCaptureFailed("Could not initialize audio unit (\(status)).")
                }

                status = AudioOutputUnitStart(unit)
                guard status == noErr else {
                    AudioUnitUninitialize(unit)
                    retainedSession.release()
                    throw AppuntiError.audioCaptureFailed("Could not start audio capture (\(status)).")
                }

                self.audioUnit = unit
                self.activeDeviceID = targetDeviceID
                self.session = session
                self.sessionRef = retainedSession
                installDeviceAliveListener(for: targetDeviceID, session: session)
            } catch {
                AudioComponentInstanceDispose(unit)
                throw error
            }
        }
    }

    public func stop() {
        lock.withLock { stopEngine() }
    }

    private func installDeviceAliveListener(for deviceID: AudioDeviceID, session: CaptureSession) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak session] _, _ in
            guard let session else { return }
            var isAlive: UInt32 = 1
            var size = UInt32(MemoryLayout<UInt32>.size)
            var checkAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsAlive,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let status = AudioObjectGetPropertyData(deviceID, &checkAddr, 0, nil, &size, &isAlive)
            if status != noErr || isAlive == 0 {
                session.reportError(AppuntiError.audioCaptureFailed("The audio input device was disconnected."))
            }
        }
        if AudioObjectAddPropertyListenerBlock(deviceID, &address, processingQueue, block) == noErr {
            aliveListenerBlock = block
        }
    }

    private func stopEngine() {
        session?.stop()

        if let deviceID = activeDeviceID, let block = aliveListenerBlock {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsAlive,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(deviceID, &address, processingQueue, block)
        }
        aliveListenerBlock = nil
        activeDeviceID = nil

        if let unit = audioUnit {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            audioUnit = nil
        }

        session?.audioUnit = nil
        session = nil
        sessionRef?.release()
        sessionRef = nil
    }
}
