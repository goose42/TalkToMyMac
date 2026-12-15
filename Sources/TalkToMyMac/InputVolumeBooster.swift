import CoreAudio
import OSLog
import TalkToMyMacCore

/// Turns a microphone's own input volume all the way up for a recording, then restores exactly
/// what it changed. Microphones without a volume control (many Bluetooth and USB ones) are left
/// as they are.
///
/// Not thread-safe: `AudioCapture` only uses it on its audio queue.
final class InputVolumeBooster {
    private var pending: (device: AudioDeviceID, previous: [UInt32: Float])?
    private let logger = Logger(subsystem: "com.talktomymac.dictate", category: "InputVolumeBooster")

    func raise(deviceUID: String) {
        restore()
        guard let device = AudioDevices.device(uid: deviceUID) else { return }
        let current = Self.volumes(of: device)
        guard !current.isEmpty else {
            logger.notice("Microphone has no input volume control; leaving it as is")
            return
        }
        var previous: [UInt32: Float] = [:]
        for (element, volume) in InputGain.changes(current: current)
        where AudioDevices.write(volume, device, Self.address(element)) {
            previous[element] = current[element]
        }
        if !previous.isEmpty { pending = (device, previous) }
    }

    func restore() {
        guard let (device, previous) = pending else { return }
        pending = nil
        for (element, volume) in previous where !AudioDevices.write(volume, device, Self.address(element)) {
            logger.error("Couldn't restore the microphone's input volume")
        }
    }

    /// The settable volume controls: the device's main one, or else one per channel.
    private static func volumes(of device: AudioDeviceID) -> [UInt32: Float] {
        func volume(_ element: UInt32) -> Float? {
            guard AudioDevices.isSettable(device, address(element)) else { return nil }
            return AudioDevices.read(Float32.self, device, address(element))
        }
        if let main = volume(kAudioObjectPropertyElementMain) { return [kAudioObjectPropertyElementMain: main] }
        var volumes: [UInt32: Float] = [:]
        for channel in UInt32(1)...8 { volumes[channel] = volume(channel) }
        return volumes
    }

    private static func address(_ element: UInt32) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                   mScope: kAudioDevicePropertyScopeInput, mElement: element)
    }
}
