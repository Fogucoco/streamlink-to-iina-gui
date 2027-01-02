import AppKit

// Options for building and checking:
//   --render-iconset <folder>   write the app icon
//   --render-ui <folder>        write pictures of the window in every state
//   --render-readme <folder>    write the pictures of the README
//   --link <url>                start with this link
let arguments = CommandLine.arguments

MainActor.assumeIsolated {
    if arguments.count == 3, arguments[1] == "--render-readme" {    // blue, whatever the user's accent color is
        UserDefaults.standard.setVolatileDomain(["AppleAccentColor": 4], forName: UserDefaults.argumentDomain)
    }
    let app = NSApplication.shared
    if arguments.count == 3, arguments[1].hasPrefix("--render-") {
        do {
            if arguments[1] == "--render-iconset" { try Drawing.writeIconset(to: arguments[2]) }
            if arguments[1] == "--render-ui" { try Drawing.writeInterface(to: arguments[2]) }
            if arguments[1] == "--render-readme" { try Drawing.writeScreenshots(to: arguments[2]) }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
    }

    // A second copy asks the running one to open its window.
    let isRunning = Bundle.main.bundleIdentifier.map {
        NSRunningApplication.runningApplications(withBundleIdentifier: $0).contains { $0 != .current && !$0.isTerminated }
    }
    if isRunning == true {
        DistributedNotificationCenter.default().postNotificationName(openRequest, object: nil, userInfo: nil, deliverImmediately: true)
        exit(0)
    }

    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
