import AppKit
import StreamCore
import SwiftUI

/// Looks for the programs again and again, so that the window follows what happens in Terminal.
@MainActor
final class DependencyModel: ObservableObject {
    @Published private(set) var missing: Set<Dependency>
    @Published private(set) var hasHomebrew: Bool
    @Published private(set) var isCopied = false
    private var timer: Timer?

    init(missing: Set<Dependency>? = nil, hasHomebrew: Bool? = nil) {
        self.missing = missing ?? ToolFinder().missing()
        self.hasHomebrew = hasHomebrew ?? ToolFinder().hasHomebrew()
    }

    var command: String? { Dependency.installCommand(for: missing) }
    /// Python comes with streamlink, so it is listed only if it is the problem.
    var shown: [Dependency] { Dependency.allCases.filter { $0 != .python || missing.contains($0) } }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func look() {
        let now = ToolFinder().missing()
        if now != missing {
            missing = now
            isCopied = false
        }
        if hasHomebrew != ToolFinder().hasHomebrew() { hasHomebrew.toggle() }
    }

    func copyCommand() {
        guard let command else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        isCopied = true
    }
}

struct DependencyView: View {
    @ObservedObject var model: DependencyModel
    let proceed: () -> Void

    private var title: String {
        switch model.missing.count {
        case 0: return tr("Everything is ready", "Всё готово")
        case 1: return tr("One program is missing", "Не хватает одной программы")
        default: return tr("Some programs are missing", "Не хватает нескольких программ")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            VStack(spacing: 0) {
                ForEach(model.shown, id: \.self) { dependency in
                    if dependency != model.shown.first { Divider().padding(.leading, 42) }
                    row(dependency, isInstalled: !model.missing.contains(dependency))
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.13)))
            if let command = model.command {
                Text(model.hasHomebrew
                     ? tr("Run this in Terminal. The list updates by itself.", "Выполните это в Терминале. Список обновится сам.")
                     : tr("Install Homebrew first, then run this in Terminal. The list updates by itself.",
                          "Сначала установите Homebrew, затем выполните это в Терминале. Список обновится сам."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(command.replacingOccurrences(of: " && ", with: " &&\n")).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
            }
            HStack {
                if model.command != nil, !model.hasHomebrew {
                    Button(tr("Get Homebrew…", "Homebrew…")) { NSWorkspace.shared.open(URL(string: "https://brew.sh")!) }
                }
                Spacer(minLength: 0)
                Button(tr("Quit", "Завершить")) { NSApp.terminate(nil) }
                if model.command == nil {
                    Button(tr("Continue", "Продолжить"), action: proceed).keyboardShortcut(.defaultAction)
                } else {
                    Button(action: model.copyCommand) {
                        Label(model.isCopied ? tr("Copied", "Скопировано") : tr("Copy Command", "Скопировать"),
                              systemImage: model.isCopied ? "checkmark" : "doc.on.doc")
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ dependency: Dependency, isInstalled: Bool) -> some View {
        HStack(spacing: 11) {
            Image(systemName: isInstalled ? "checkmark.circle.fill" : "circle.dashed").font(.system(size: 19))
                .foregroundStyle(isInstalled ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            VStack(alignment: .leading, spacing: 1) {
                Text(dependency.name).fontWeight(.medium)
                Text(dependency.purpose).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(isInstalled ? tr("Installed", "Установлено") : tr("Not found", "Не найдено"))
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .accessibilityElement(children: .combine)
    }
}

private extension Dependency {
    var purpose: String {
        switch self {
        case .iina: return tr("the player", "плеер")
        case .streamlink: return tr("gets the stream from the site", "берёт стрим с сайта")
        case .ffmpeg: return tr("prepares the video for the player", "готовит видео для плеера")
        case .python: return tr("connects the other programs", "связывает остальные программы")
        }
    }
}

@MainActor
final class DependencyWindowController: NSWindowController, NSWindowDelegate {
    private let model = DependencyModel()
    /// Whether the user goes on with everything installed. Otherwise the window was just closed.
    var onClosed: ((_ isReady: Bool) -> Void)?
    private var isReady = false

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 320),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = appName
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: window)
        window.delegate = self
        let hosting = NSHostingController(rootView: DependencyView(model: model, proceed: { [weak self] in
            self?.isReady = true
            self?.close()
        }))
        hosting.sizingOptions = [.preferredContentSize]
        window.contentViewController = hosting
        model.start()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func present() {
        if window?.isVisible == false {
            window?.layoutIfNeeded()
            window?.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model.stop()
        onClosed?(isReady)
        onClosed = nil
    }
}
