import AppKit
import StreamCore

let appName = "Streamlink to IINA"
let openRequest = Notification.Name("app.streamlink-to-iina.open")

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let updates = Updates()
    private let favorites = FavoritesModel()
    private var windows: [StreamWindowController] = []
    private var dialogs: [Dialog] = []
    private var sessions: [String: PlayerSession] = [:]
    /// Sessions whose IINA is not open yet, and whether their stream is there.
    private var waiting: [String: (name: String, isReady: Bool)] = [:]
    /// What the windows were loading when the app stopped it to restart for an update.
    private var interrupted: [(window: StreamWindowController, link: StreamLink?, title: String, quality: String?)] = []
    /// The windows of sessions whose stream has ended.
    private var waitWindows: [String: WaitWindowController] = [:]
    /// Sessions with a stuck picture. nil: the user has hidden the window.
    private var troubleWindows: [String: TroubleWindowController?] = [:]
    private var settingsWindow: SettingsWindowController?
    private var dependencyWindow: DependencyWindowController?
    /// What the user wanted to do before the missing programs got in the way.
    private var postponed: (@MainActor () -> Void)?
    private var players: [String: Int32] = [:]      // process ids of IINA
    /// The app in front before this one: the one a service request comes from.
    private var lastExternalApp = NSWorkspace.shared.frontmostApplication
    private var gotServiceRequest = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make()
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app != .current else { return }
            MainActor.assumeIsolated { self?.lastExternalApp = app }
        }
        DistributedNotificationCenter.default().addObserver(forName: openRequest, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.openByHand() }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        LogStore.shared.write("launched")
        updates.isPlaying = { [weak self] in self.map { $0.sessions.count > $0.waiting.count } ?? false }
        updates.onAnswered = { [weak self] in self?.openWaiting() }
        updates.beforeRelaunch = { [weak self] in self?.prepareRelaunch($0) }
        updates.onFailure = { [weak self] message in
            self?.showDialog(.unexpected(message))
            self?.continueInterrupted()
        }
        favorites.isShown = { [weak self] in self?.windows.contains { $0.model.phase == .input } == true }
        updates.onFinished = { [weak self] in self?.updatePresence() }
        // Not in a simulation (scripts/simulate.sh).
        if ProcessInfo.processInfo.environment["STREAMLINK_TO_IINA_BIN"] == nil { updates.start() }
        let isDefault = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? true
        // A launch by the Services menu is followed by the request. If none comes, show the field.
        DispatchQueue.main.asyncAfter(deadline: .now() + (isDefault ? 0.3 : 3)) { [weak self] in
            guard let self, !self.gotServiceRequest, !self.hasWindow, !Updates.isTest else { return }
            if let stream = InterruptedStream.take() {
                self.whenReady { self.openWindow(typed: stream.isTyped).model.open(stream.link, title: stream.title, quality: stream.quality) }
                return
            }
            let arguments = CommandLine.arguments
            if arguments.count == 3, arguments[1] == "--link" {
                self.whenReady { self.openWindow(typed: true).model.submit(arguments[2]) }
            } else {
                self.openByHand()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openByHand()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Command-Q closes the windows. The app stays until the last player is gone, unless the user logs out.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let isLogout = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
        if sessions.isEmpty || isLogout { return .terminateNow }
        windows.forEach { $0.close() }
        waitWindows.values.forEach { $0.close() }
        settingsWindow?.close()
        dependencyWindow?.close()
        return sessions.isEmpty ? .terminateNow : .terminateCancel
    }

    /// The user may have installed the chat plugin meanwhile.
    func applicationDidBecomeActive(_ notification: Notification) { windows.forEach { $0.model.refreshChatTip() } }

    func applicationWillTerminate(_ notification: Notification) {
        windows.forEach { $0.model.cancel() }
        waitWindows.values.forEach { $0.model.stop() }
    }

    // MARK: Windows

    /// Finder, Spotlight or Dock.
    private func openByHand() {
        if let window = windows.last(where: { $0.model.phase == .input }) ?? windows.last {
            window.bringToFront()
        } else {
            whenReady { _ = self.openWindow(typed: true) }
        }
    }

    @objc func newWindow(_ sender: Any?) { whenReady { _ = self.openWindow(typed: true) } }

    /// Does nothing but show what is missing until all programs are installed.
    private func whenReady(_ action: @escaping @MainActor () -> Void) {
        if dependencyWindow == nil {
            let missing = ToolFinder().missing()
            if missing.isEmpty { return action() }
            LogStore.shared.write("missing: \(missing.map(\.name).sorted().joined(separator: ", "))")
            let controller = DependencyWindowController()
            controller.onClosed = { [weak self] isReady in
                guard let self else { return }
                let action = self.postponed
                self.postponed = nil
                self.dependencyWindow = nil
                if isReady { action?() }
                self.updatePresence()
            }
            dependencyWindow = controller
            updatePresence()
        }
        postponed = action
        dependencyWindow?.present()
    }

    @objc func openSettings(_ sender: Any?) {
        if settingsWindow == nil {
            let model = SettingsModel(offersUpdates: updates.isOffering) { [weak self] in self?.updates.isOffering = $0 }
            model.onChatTipChanged = { [weak self] in self?.windows.forEach { $0.model.refreshChatTip() } }
            let controller = SettingsWindowController(model: model)
            controller.onClosed = { [weak self] in
                self?.settingsWindow = nil
                self?.updatePresence()
            }
            controller.onResetOrder = { [weak self] in self?.favorites.resetOrder() }
            settingsWindow = controller
            updatePresence()
        }
        settingsWindow?.present()
    }

    @objc func resetSettings(_ sender: Any?) {
        openSettings(sender)
        settingsWindow?.askToReset()
    }

    @objc func checkForUpdates(_ sender: Any?) { updates.check() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(checkForUpdates(_:)) || updates.canCheck
    }

    private func openWindow(typed: Bool) -> StreamWindowController {
        let controller = StreamWindowController(typed: typed, favorites: favorites)
        controller.onClosed = { [weak self] closed in
            self?.windows.removeAll { $0 === closed }
            self?.updatePresence()
        }
        controller.showDialog = { [weak self] in self?.showDialog($0) }
        controller.model.onChatTipHidden = { [weak self] in
            self?.windows.forEach { $0.model.refreshChatTip() }
            self?.settingsWindow?.model.refresh()
        }
        controller.model.play = { [weak self] link, quality, title, onEvent in
            guard let self else { throw CancellationError() }
            return try self.startSession(link, quality: quality, title: title, onEvent: onEvent)
        }
        windows.append(controller)
        updatePresence()
        controller.present(offset: windows.count - 1)
        return controller
    }

    private func showDialog(_ failure: Failure, context: String? = nil) {
        let dialog = Dialog(failure, context: context) { [weak self] closed in
            self?.dialogs.removeAll { $0 === closed }
            self?.updatePresence()
        }
        dialogs.append(dialog)
        dialog.show()
    }

    /// The Dock icon exists only while a window is open. Quits when there is nothing left to do.
    private func updatePresence() {
        let policy: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        guard isIdle else { return }
        // Later: a window that is closing may be followed by a dialog or a new session.
        DispatchQueue.main.async { [self] in
            if isIdle { NSApp.terminate(nil) }
        }
    }

    private var hasWindow: Bool { !windows.isEmpty || !waitWindows.isEmpty || settingsWindow != nil || dependencyWindow != nil }

    private var isIdle: Bool { !hasWindow && dialogs.isEmpty && sessions.isEmpty && !updates.isBusy }

    // MARK: Service

    /// "Streamlink to IINA" in the Services menu; see NSServices in Info.plist.
    @objc func streamlinkToIINA(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        gotServiceRequest = true
        let front = NSWorkspace.shared.frontmostApplication
        let app = front == .current ? lastExternalApp : front ?? lastExternalApp
        if let app, let bundleID = app.bundleIdentifier, Browser.isSupported(bundleID) {
            let source = StreamModel.Source(bundleID: bundleID, name: app.localizedName ?? bundleID)
            whenReady { self.openWindow(typed: false).model.readTab(source) }
        } else {
            let name = app?.localizedName
            whenReady {
                let model = self.openWindow(typed: true).model
                model.openField()
                model.onFailure?(.unsupportedBrowser(name))
            }
        }
    }

    // MARK: Playback

    private func startSession(_ link: StreamLink, quality: QualityRequest, title: String,
                              onEvent: @escaping (PlayerSession.Event) -> Bool) throws -> PlayerSession {
        let tools = try ToolFinder().all().get()
        guard let script = Bundle.main.path(forResource: "safari-to-iina-player", ofType: nil) else {
            throw Failure.unexpected(tr("The app is damaged. Install it again.", "Приложение повреждено. Установите его заново."))
        }
        let files = LogStore.shared.newSession(active: Set(sessions.keys))
        LogStore.shared.write("session \(files.id): \(quality.streams), live: \(link.isLive)")
        let session = try PlayerSession(link: link, quality: quality, title: title, tools: tools,
                                        script: script, files: files) { [weak self] event in
            MainActor.assumeIsolated {
                LogStore.shared.write("session \(files.id): \(event)")
                let handled = onEvent(event)
                switch event {
                case .quality:
                    break
                case .ready:
                    self?.waiting[files.id]?.isReady = true
                    self?.openWaiting()
                case .started:
                    if let channel = link.channel { self?.favorites.started(channel) }
                case .opened(let pid):
                    self?.players[files.id] = pid
                case .failed(let failure):
                    if !handled { self?.showDialog(failure, context: title) }     // the window is gone
                case .trouble(let trouble):
                    self?.showTrouble(trouble, id: files.id, link: link, title: title)
                case .moving:
                    self?.hideTrouble(files.id, showPlayer: true)
                case .ended(let failure):
                    self?.hideTrouble(files.id)
                    self?.streamEnded(files.id, link: link, title: title, failure: failure)
                case .finished:
                    // The player is closed, so there is nothing to wait for.
                    self?.sessions[files.id] = nil
                    self?.waiting[files.id] = nil
                    self?.openWaiting()
                    self?.players[files.id] = nil
                    self?.hideTrouble(files.id)
                    self?.waitWindows[files.id]?.close()
                    self?.updatePresence()
                }
            }
        }
        sessions[files.id] = session
        waiting[files.id] = (link.channel?.name ?? title, false)
        openWaiting()
        return session
    }

    /// Opens IINA for the streams that are there, unless the user has to answer about an update first.
    private func openWaiting() {
        updates.show(waiting.max { $0.key < $1.key }?.value)
        guard !updates.isAsking else { return }
        for (id, stream) in waiting where stream.isReady {
            waiting[id] = nil
            sessions[id]?.open()
        }
    }

    /// Keeps the stream for the new version and stops everything.
    private func prepareRelaunch(_ completion: @escaping @MainActor () -> Void) {
        if let model = windows.last(where: { $0.model.phase != .input && $0.model.link != nil })?.model, let link = model.link {
            InterruptedStream(link: link, title: model.title, isTyped: model.isTyped,
                              quality: model.pickedQuality).save()
        }
        interrupted = windows.filter { $0.model.phase != .input }.map { window in
            (window, window.model.link, window.model.title, window.model.pickedQuality)
        }
        windows.forEach { $0.model.cancel() }
        waitUntilStopped(attempts: 100, completion)      // a session may take 8 s
    }

    /// The restart didn't happen, so every stopped stream goes on in its own window.
    private func continueInterrupted() {
        _ = InterruptedStream.take()
        for (window, link, title, quality) in interrupted where windows.contains(where: { $0 === window }) {
            if let link {
                window.model.open(link, title: title, quality: quality)
            } else if !window.model.returnToFavorites() {
                window.close()
            }
        }
        interrupted = []
    }

    private func waitUntilStopped(attempts: Int, _ completion: @escaping @MainActor () -> Void) {
        if sessions.isEmpty || attempts == 0 { return completion() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.waitUntilStopped(attempts: attempts - 1, completion) }
    }

    private func showTrouble(_ trouble: PlayerSession.Trouble, id: String, link: StreamLink, title: String) {
        if troubleWindows[id] == nil {
            let controller = TroubleWindowController(caption: favorites.caption(link, title: title))
            controller.model.onTryNow = { [weak self] in self?.sessions[id]?.retryNow() }
            controller.model.onGiveUp = { [weak self] in self?.sessions[id]?.stop() }
            controller.onClosed = { [weak self] in
                guard let self, self.troubleWindows[id] != nil else { return }
                self.troubleWindows.updateValue(nil, forKey: id)
            }
            troubleWindows.updateValue(controller, forKey: id)
            controller.model.update(trouble)
            controller.present()
        } else if case .some(.some(let controller)) = troubleWindows[id] {
            controller.model.update(trouble)
        }
    }

    private func hideTrouble(_ id: String, showPlayer: Bool = false) {
        guard case .some(.some(let controller)) = troubleWindows.removeValue(forKey: id) else { return }
        if showPlayer, NSApp.isActive, let pid = players[id] {
            Handover.activate(pid: pid) { controller.close() }
        } else {
            controller.close()
        }
    }

    /// Says that the stream is over and offers to wait for it. The IINA window stays as it is meanwhile.
    private func streamEnded(_ id: String, link: StreamLink, title: String, failure: Failure) {
        let controller = WaitWindowController(link: link, caption: favorites.caption(link, title: title), failure: failure)
        var isBack = false
        controller.onClosed = { [weak self] in
            self?.waitWindows[id] = nil
            if !isBack { self?.sessions[id]?.stop() }
            self?.updatePresence()
        }
        controller.model.onBack = { [weak self, weak controller] in
            guard let self else { return }
            isBack = true
            self.sessions[id]?.resume()
            Handover.activate(pid: self.players[id] ?? 0) { controller?.close() }
        }
        waitWindows[id] = controller
        updatePresence()
        controller.present()
    }
}

enum MainMenu {
    @MainActor static func make() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (title, action, key) in items { menu.addItem(withTitle: title, action: action, keyEquivalent: key) }
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        add(appName, [
            (tr("About \(appName)", "О приложении \(appName)"), #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            (tr("Check for Updates…", "Проверить обновления…"), #selector(AppDelegate.checkForUpdates(_:)), ""),
            (tr("Settings…", "Настройки…"), #selector(AppDelegate.openSettings(_:)), ","),
            (tr("Reset Settings…", "Сбросить настройки…"), #selector(AppDelegate.resetSettings(_:)), ""),
            (tr("Quit \(appName)", "Завершить \(appName)"), #selector(NSApplication.terminate(_:)), "q"),
        ])
        add(tr("File", "Файл"), [
            (tr("New Window", "Новое окно"), #selector(AppDelegate.newWindow(_:)), "n"),
            (tr("Close Window", "Закрыть окно"), #selector(NSWindow.performClose(_:)), "w"),
        ])
        add(tr("Edit", "Правка"), [
            (tr("Undo", "Отменить"), Selector(("undo:")), "z"),
            (tr("Cut", "Вырезать"), #selector(NSText.cut(_:)), "x"),
            (tr("Copy", "Копировать"), #selector(NSText.copy(_:)), "c"),
            (tr("Paste", "Вставить"), #selector(NSText.paste(_:)), "v"),
            (tr("Select All", "Выбрать всё"), #selector(NSText.selectAll(_:)), "a"),
        ])
        return main
    }
}
