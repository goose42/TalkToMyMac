import AppKit

/// Shows the Dock icon and Cmd-Tab entry while any of the app's windows is open. The app is
/// otherwise menu-bar-only, which leaves no way back to a window that's been covered.
@MainActor
enum DockPresence {
    private static var open: Set<ObjectIdentifier> = []

    static func windowOpened(_ owner: AnyObject) {
        open.insert(ObjectIdentifier(owner))
        NSApp.setActivationPolicy(.regular)
    }

    static func windowClosed(_ owner: AnyObject) {
        open.remove(ObjectIdentifier(owner))
        if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}
