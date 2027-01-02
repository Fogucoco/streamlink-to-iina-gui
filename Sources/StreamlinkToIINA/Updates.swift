import AppKit
import Sparkle
import StreamCore

/// Looks for new versions once a day and asks what to do with them. Nothing is installed without a yes.
/// Sparkle does the work. Its own windows are used only for a check that the user asked for.
/// The settings are in Info.plist, see build.sh.
@MainActor
final class Updates: NSObject, SPUUpdaterDelegate, SPUUserDriver {
    enum Answer: String { case now, quit, skip, later }

    /// A window of the updater is open or an update is loading, so the app must not quit by itself.
    private(set) var isBusy = false
    /// The user has not decided yet, or the app is about to restart. IINA must not open meanwhile.
    private(set) var isAsking = false
    var onFinished: () -> Void = {}
    var onAnswered: () -> Void = {}
    var onFailure: (String) -> Void = { _ in }
    /// Stops all streams that are loading, then calls back.
    var beforeRelaunch: (@escaping @MainActor () -> Void) -> Void = { $0() }
    /// Whether a stream is playing. Then the question waits for the next launch.
    var isPlaying: () -> Bool = { false }

    /// Set by scripts/test-update.sh: this answer is given without a window, and the app opens none at all.
    private static let testAnswer = ProcessInfo.processInfo.environment["STREAMLINK_TO_IINA_UPDATE_TEST"]
    static var isTest: Bool { testAnswer != nil }

    private static let askAtLaunch = "asksAboutUpdateAtLaunch"
    private lazy var standard = SPUStandardUserDriver(hostBundle: .main, delegate: nil)
    private lazy var updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
    private var window: UpdateWindowController?
    private var stream: (name: String, isReady: Bool)?
    private var answer: Answer?
    private var expectedLength: UInt64 = 0
    private var loadedLength: UInt64 = 0

    func start() {
        do { try updater.start() } catch { return LogStore.shared.write("updates: \(error.localizedDescription)") }
        if UserDefaults.standard.bool(forKey: Self.askAtLaunch), isOffering {
            UserDefaults.standard.removeObject(forKey: Self.askAtLaunch)
            updater.checkForUpdatesInBackground()
        }
    }

    var canCheck: Bool { updater.canCheckForUpdates }
    func check() { updater.checkForUpdates() }

    /// Sparkle keeps the choice.
    var isOffering: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { updater.automaticallyChecksForUpdates = newValue }
    }

    /// Shows the stream that is loading behind the question.
    func show(_ stream: (name: String, isReady: Bool)?) {
        self.stream = stream
        window?.model.stream = stream
    }

    private func finish() {
        isAsking = false
        window?.dismiss()
        window = nil
        answer = nil
        onAnswered()
        guard isBusy else { return }
        isBusy = false
        onFinished()
    }

    private func askAtNextLaunch() { UserDefaults.standard.set(true, forKey: Self.askAtLaunch) }

    // MARK: The question

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        standard.dismissUpdateInstallation()    // its "checking" window
        LogStore.shared.write("update: \(item.displayVersionString) found")
        // The user has already chosen "On Quit".
        if !state.userInitiated && state.stage == .installing { return reply(.dismiss) }
        if !state.userInitiated && isPlaying() {
            askAtNextLaunch()
            return reply(.dismiss)
        }
        isBusy = true
        isAsking = true
        let isLoaded = state.stage == .installing
        let decide: (Answer) -> Void = { [weak self] in self?.decide($0, isLoaded: isLoaded, reply) }
        if let test = Self.testAnswer { return decide(Answer(rawValue: test) ?? .later) }
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let model = UpdateModel(version: item.displayVersionString, current: current,
                                points: ReleaseNotes.points(item.itemDescription), canUpdateNow: !isPlaying())
        model.stream = stream
        window = UpdateWindowController(model: model, onAnswer: decide)
        window?.present()
    }

    private func decide(_ answer: Answer, isLoaded: Bool, _ reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard self.answer == nil else { return }
        LogStore.shared.write("update: answer \(answer.rawValue)")
        self.answer = answer
        switch answer {
        case .now:
            window?.model.progress = 0
            // An update that was loaded for "On Quit" is installed at once, without showReady(toInstallAndRelaunch:).
            if isLoaded { beforeRelaunch { reply(.install) } } else { reply(.install) }
        case .quit where isLoaded:      // it is installed on quit anyway
            reply(.dismiss)
            finish()
        case .quit:
            window?.dismiss()
            window = nil
            isAsking = false
            onAnswered()
            reply(.install)             // loads it; showReady(toInstallAndRelaunch:) goes on
        case .skip:
            reply(.skip)
            finish()
        case .later:
            reply(.dismiss)
            finish()
        }
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        if answer == .now {
            LogStore.shared.write("update: installing now")
            beforeRelaunch { reply(.install) }
        } else {
            LogStore.shared.write("update: will be installed on quit")
            reply(.dismiss)
            finish()
        }
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        LogStore.shared.write("update: \(error.localizedDescription)")
        let failed = answer
        guard failed != nil else { return standard.showUpdaterError(error, acknowledgement: acknowledgement) }
        // Sparkle's alert is modal and would get in the way of the stream.
        if failed == .quit { askAtNextLaunch() }
        acknowledgement()
        if failed == .now {
            onFailure(tr("The update could not be installed: ", "Не удалось установить обновление: ") + error.localizedDescription)
        }
        finish()
    }

    // MARK: Progress

    func showDownloadInitiated(cancellation: @escaping () -> Void) { (expectedLength, loadedLength) = (0, 0) }
    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) { expectedLength = length }
    func showDownloadDidReceiveData(ofLength length: UInt64) {
        loadedLength += length
        if expectedLength > 0 { window?.model.progress = min(1, Double(loadedLength) / Double(expectedLength)) }
    }
    func showDownloadDidStartExtractingUpdate() { window?.model.progress = 1 }
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        if !terminated, answer == .now { quitAgain(attempts: 10, retryTerminatingApplication) }
    }

    /// The app refuses to quit while a session is still stopping. Sparkle asks only once.
    private func quitAgain(attempts: Int, _ quit: @escaping () -> Void) {
        guard attempts > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.answer == .now else { return }
            quit()
            self.quitAgain(attempts: attempts - 1, quit)
        }
    }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }

    // MARK: A check that the user asked for

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        isBusy = true
        standard.showUserInitiatedUpdateCheck(cancellation: cancellation)
    }
    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        standard.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement)
    }
    func showUpdateInFocus() {
        if let window { window.present() } else { standard.showUpdateInFocus() }
    }
    func dismissUpdateInstallation() { standard.dismissUpdateInstallation() }

    // MARK: Not needed

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    // MARK: SPUUpdaterDelegate

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        LogStore.shared.write("update check: \(error?.localizedDescription ?? "done")")
        // A silent check can end before the first window opens. It must not make the app quit.
        if isBusy { finish() }
    }
}
