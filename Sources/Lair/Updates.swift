import Foundation
import LairCore
import Observation
import Sparkle

/// Sparkle with gentle reminders: a scheduled check opens no window, the panel and menu-bar icon show `reminder`.
@Observable @MainActor final class Updates: NSObject, @preconcurrency SPUStandardUserDriverDelegate,
    @preconcurrency SPUUpdaterDelegate {
    private(set) var reminder = UpdateReminder()
    @ObservationIgnored var takesReleaseCandidates: Bool {
        didSet { if takesReleaseCandidates != oldValue { controller?.updater.resetUpdateCycleAfterShortDelay() } }
    }
    @ObservationIgnored private var controller: SPUStandardUpdaterController?

    init(takesReleaseCandidates: Bool) {
        self.takesReleaseCandidates = takesReleaseCandidates
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
    }

    /// The version this app was built as; nil in a development build.
    static var runningVersion: String? { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String }

    func install() {
        controller?.checkForUpdates(nil)
    }

    /// The channel scripts/publish-release.sh puts release candidates in; full releases are always offered.
    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        takesReleaseCandidates ? ["rc"] : []
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        reminder.found(update.displayVersionString, userInitiated: state.userInitiated)
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        reminder.seen()
    }

    func standardUserDriverWillFinishUpdateSession() {
        reminder.seen()
    }
}
