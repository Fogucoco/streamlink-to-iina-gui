import AppKit
import StreamCore

/// Brings IINA to the front. macOS lets only the active app pass its place on, so a window of this app
/// has to stay until `completion`.
@MainActor
enum Handover {
    static func activate(pid: Int32, completion: @escaping @MainActor () -> Void) {
        guard NSApp.isActive, let iina = NSRunningApplication(processIdentifier: pid) else {
            return completion()     // the user has moved on to another app: don't interrupt
        }
        if #available(macOS 14, *) {
            NSApp.yieldActivation(to: iina)
            iina.activate(from: .current, options: .activateAllWindows)
        } else {
            iina.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        }
        wait(for: iina, until: Date().addingTimeInterval(2), completion)
    }

    private static func wait(for iina: NSRunningApplication, until deadline: Date, _ completion: @escaping @MainActor () -> Void) {
        if iina.isActive || Date() > deadline {
            LogStore.shared.write("IINA in front: \(iina.isActive)")
            return completion()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { wait(for: iina, until: deadline, completion) }
    }
}
