import AppKit
import Observation
import OSLog
import Sparkle
import TalkToMyMacCore

/// Updates the app from GitHub Releases with Sparkle. Nil in builds made from source; see
/// `UpdateConfiguration`.
@available(macOS 26.0, *)
@MainActor
@Observable
final class AppUpdater: NSObject {
    /// The version a background check found, until the user has seen it.
    private(set) var availableVersion: String?

    @ObservationIgnored private var controller: SPUStandardUpdaterController!
    @ObservationIgnored private var gate = UpdateRelaunchGate()
    @ObservationIgnored private var relaunch: (() -> Void)?
    @ObservationIgnored private let logger = Logger(subsystem: "com.talktomymac.dictate", category: "Updater")

    init?(bundle: Bundle = .main) {
        guard UpdateConfiguration(info: bundle.infoDictionary ?? [:]) != nil else { return nil }
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
    }

    var canCheckForUpdates: Bool { controller.updater.canCheckForUpdates }

    var checksAutomatically: Bool {
        get {
            access(keyPath: \.checksAutomatically)
            return controller.updater.automaticallyChecksForUpdates
        }
        set {
            withMutation(keyPath: \.checksAutomatically) {
                controller.updater.automaticallyChecksForUpdates = newValue
            }
        }
    }

    /// Checks now, or shows the update a background check already found.
    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    // MARK: Dictation in progress

    func setRecording(_ recording: Bool) {
        gate.setRecording(recording)
        relaunchIfReady()
    }

    func beginProcessing() { gate.beginProcessing() }

    func endProcessing() {
        gate.endProcessing()
        relaunchIfReady()
    }

    private func relaunchIfReady() {
        guard gate.takePostponedRelaunch() else { return }
        logger.notice("Dictation finished; relaunching to update")
        relaunch?()
        relaunch = nil
    }
}

@available(macOS 26.0, *)
extension AppUpdater: @MainActor SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard gate.postponeIfBusy() else { return false }
        logger.notice("Waiting for the current dictation before updating")
        relaunch = installHandler
        return true
    }
}

@available(macOS 26.0, *)
extension AppUpdater: @MainActor SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// A window opening by itself would take the focus from the app being dictated into, so
    /// background checks only change the menu item.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        if !handleShowingUpdate { availableVersion = update.displayVersionString }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        availableVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}
