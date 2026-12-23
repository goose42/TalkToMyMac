import Foundation

/// The System Settings permission that lets the app paste into other apps and watch for Fn and
/// mouse-button shortcuts.
///
/// macOS 27.3 split Accessibility in two. The setting still called "Accessibility" now lists only
/// apps with an assistive designation, so this app has to be allowed under the other one.
public enum ControlPermission: Equatable, Sendable {
    case accessibility
    case protectionOverride

    public init(macOS version: OperatingSystemVersion) {
        let isSplit = (version.majorVersion, version.minorVersion) >= (27, 3)
        self = isSplit ? .protectionOverride : .accessibility
    }

    public static let current = ControlPermission(macOS: ProcessInfo.processInfo.operatingSystemVersion)

    /// The setting's name exactly as System Settings shows it.
    public var settingName: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .protectionOverride: return "System & App Protection Override"
        }
    }

    public var settingsPath: String { "Privacy & Security → \(settingName)" }

    /// How to turn it on, for people who weren't prompted or who dismissed the prompt.
    public var instructions: String {
        switch self {
        case .accessibility:
            return "Turn on TalkToMyMac in System Settings → \(settingsPath), then relaunch the app."
        case .protectionOverride:
            return """
                In System Settings → \(settingsPath), allow TalkToMyMac. If it isn’t listed, add it \
                from your Applications folder and choose Override System Protections. Then relaunch the app.
                """
        }
    }
}
