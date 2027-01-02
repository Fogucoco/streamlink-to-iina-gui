import AppKit
import StreamCore

/// Brings IINA to the front. macOS lets only the active app pass its place on, so a window of this app
/// has to stay until `completion`. `HandoverPlan` has the rules.
@MainActor
enum Handover {
    static func activate(pid: Int32, completion: @escaping @MainActor () -> Void) {
        guard let iina = NSRunningApplication(processIdentifier: pid) else {
            LogStore.shared.write("handover: no process \(pid)")
            return completion()
        }
        let start = Date()
        step(HandoverPlan(start: start), iina, start: start, completion)
    }

    private static func step(_ plan: HandoverPlan, _ iina: NSRunningApplication, start: Date,
                             _ completion: @escaping @MainActor () -> Void) {
        var plan = plan
        let screen = HandoverPlan.Screen(appIsActive: NSApp.isActive, playerIsActive: iina.isActive,
                                         playerHasWindow: hasWindow(iina.processIdentifier))
        switch plan.next(screen, at: Date()) {
        case .finish(let outcome):
            log("handover: \(outcome)", start, iina)
            completion()
            // The focus can still change after the window of this app has closed.
            for delay in [0.3, 1.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { log("handover: later", start, iina) }
            }
            return
        case .activate:
            log("handover: activating IINA", start, iina)
            request(iina)
        case .wait:
            break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { step(plan, iina, start: start, completion) }
    }

    private static func request(_ iina: NSRunningApplication) {
        if #available(macOS 14, *) {
            NSApp.yieldActivation(to: iina)
            iina.activate(from: .current, options: .activateAllWindows)
        } else {
            iina.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        }
    }

    /// Whether the process shows a window on the current Space. Needs no permission. With "Always float on top"
    /// in IINA, its window is above the normal layer, but still below menus and the Dock.
    static func hasWindow(_ pid: pid_t) -> Bool {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains {
            guard $0[kCGWindowOwnerPID as String] as? pid_t == pid, let layer = $0[kCGWindowLayer as String] as? Int else { return false }
            return (NSWindow.Level.normal.rawValue...NSWindow.Level.floating.rawValue).contains(layer)
        }
    }

    private static func log(_ message: String, _ start: Date, _ iina: NSRunningApplication) {
        let seconds = String(format: "%.2f", Date().timeIntervalSince(start))
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
        LogStore.shared.write("\(message) after \(seconds) s; IINA's window: \(hasWindow(iina.processIdentifier)), in front: \(front)")
    }
}
