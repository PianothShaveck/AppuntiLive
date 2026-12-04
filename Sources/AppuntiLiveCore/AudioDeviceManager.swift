import CoreAudio
import Foundation

public final class AudioDeviceManager: @unchecked Sendable {
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private let lock = NSLock()
    private let listenerQueue = DispatchQueue(label: "AppuntiLive.AudioDevices")
    private var listener: AudioObjectPropertyListenerBlock?
    private var listenerID: UUID?
    private var registeredSelectors = [AudioObjectPropertySelector]()

    public init() {}

    deinit {
        stopObserving()
    }

    public static func listInputDevices() -> [AudioInputDevice] {
        var address = propertyAddress(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let deviceSize = MemoryLayout<AudioDeviceID>.stride
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / deviceSize)
        let status = devices.withUnsafeMutableBytes { bytes in
            AudioObjectGetPropertyData(system, &address, 0, nil, &size, bytes.baseAddress!)
        }
        guard status == noErr else { return [] }

        let defaultID = defaultInputDeviceID()
        return devices.prefix(Int(size) / deviceSize).compactMap { device in
            let channelCount = inputChannels(for: device)
            guard channelCount > 0,
                  let name = stringProperty(kAudioObjectPropertyName, on: device),
                  let uid = stringProperty(kAudioDevicePropertyDeviceUID, on: device) else { return nil }

            var sampleRate: Float64 = 0
            var transport: UInt32 = 0
            _ = readProperty(kAudioDevicePropertyNominalSampleRate, on: device, into: &sampleRate)
            _ = readProperty(kAudioDevicePropertyTransportType, on: device, into: &transport)
            return AudioInputDevice(
                id: device,
                uid: uid,
                name: name,
                channelCount: channelCount,
                sampleRate: sampleRate,
                isDefault: device == defaultID,
                isVirtual: transport == kAudioDeviceTransportTypeVirtual
            )
        }
    }

    public static func defaultInputDeviceID() -> UInt32? {
        var device = AudioDeviceID(kAudioObjectUnknown)
        guard readProperty(kAudioHardwarePropertyDefaultInputDevice, on: system, into: &device),
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    public func startObserving(onChange: @escaping @Sendable ([AudioInputDevice]) -> Void) {
        lock.withLock {
            removeListeners()
            let id = UUID()
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                guard let self, self.lock.withLock({ self.listenerID == id }) else { return }
                let devices = Self.listInputDevices()
                guard self.lock.withLock({ self.listenerID == id }) else { return }
                onChange(devices)
            }

            listener = block
            listenerID = id
            for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
                var address = Self.propertyAddress(selector)
                if AudioObjectAddPropertyListenerBlock(Self.system, &address, listenerQueue, block) == noErr {
                    registeredSelectors.append(selector)
                }
            }
        }
    }

    public func stopObserving() {
        lock.withLock { removeListeners() }
    }

    private func removeListeners() {
        guard let listener else { return }
        listenerID = nil
        for selector in registeredSelectors {
            var address = Self.propertyAddress(selector)
            AudioObjectRemovePropertyListenerBlock(Self.system, &address, listenerQueue, listener)
        }
        registeredSelectors.removeAll()
        self.listener = nil
    }

    private static func propertyAddress(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func readProperty<T>(
        _ selector: AudioObjectPropertySelector,
        on object: AudioObjectID,
        into value: inout T
    ) -> Bool {
        var address = propertyAddress(selector)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutableBytes(of: &value) { bytes in
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, bytes.baseAddress!) == noErr
        }
    }

    private static func stringProperty(_ selector: AudioObjectPropertySelector, on object: AudioObjectID) -> String? {
        var value: Unmanaged<CFString>?
        guard readProperty(selector, on: object, into: &value) else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func inputChannels(for device: AudioDeviceID) -> Int {
        var address = propertyAddress(kAudioDevicePropertyStreamConfiguration, scope: kAudioDevicePropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioBufferList>.size else { return 0 }

        let storage = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { storage.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, storage) == noErr else { return 0 }

        let buffers = UnsafeMutableAudioBufferListPointer(storage.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}
