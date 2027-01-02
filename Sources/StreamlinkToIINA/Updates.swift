import AppKit
import Sparkle
import StreamCore

/// Checks for new versions once a day, downloads them in the background and installs them when the app quits.
/// The settings are in Info.plist, see build.sh.
@MainActor
final class Updates: NSObject, SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate {
    /// A window of the updater may be open, so the app must not quit by itself.
    private(set) var isBusy = false
    var onFinished: () -> Void = {}
    /// Whether a stream is playing. Then the app quits much later and must not open again after that.
    var isPlaying: () -> Bool = { false }

    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)

    func start() { controller.startUpdater() }

    var canCheck: Bool { controller.updater.canCheckForUpdates }
    func check() { controller.checkForUpdates(nil) }

    /// Checks and downloads in the background. Sparkle keeps the choice.
    var isAutomatic: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set {
            controller.updater.automaticallyChecksForUpdates = newValue
            controller.updater.automaticallyDownloadsUpdates = newValue
        }
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        if updateCheck == .updates { isBusy = true }    // the user asked, so there will be an answer
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        isBusy = true
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool { !isPlaying() }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        LogStore.shared.write("update: \(item.displayVersionString) will be installed on quit")
        return false
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        LogStore.shared.write("update: installing \(item.displayVersionString)")
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        LogStore.shared.write("update check: \(error?.localizedDescription ?? "done")")
        // A silent check can end before the first window opens. It must not make the app quit.
        guard isBusy else { return }
        isBusy = false
        onFinished()
    }
}
