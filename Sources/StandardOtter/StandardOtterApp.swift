import AppKit
import SwiftUI

@main
struct StandardOtterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings { EmptyView() }
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
            .commands {
                CommandGroup(replacing: .appSettings) { }
                CommandGroup(replacing: .newItem) {
                    Button("New Window") { delegate.newWindow() }
                        .keyboardShortcut("n")
                }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var windows: [UUID: (NSWindow, WindowModel)] = [:]
    private var windowOrder: [UUID] = []
    private var environment: LoadedEnvironment?
    private var saveTask: DispatchWorkItem?
    private var writeTask: DispatchWorkItem?
    private var quitting = false
    private var restoring = true
    private var pendingNewWindows = 0
    private let shellEnvironment: ShellEnvironment
    private let saveQueue = DispatchQueue(label: "StandardOtter.session-save")
    private let sessionURL: URL

    override convenience init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Standard Otter", isDirectory: true)
        self.init(sessionURL: directory.appendingPathComponent("session.json"), shellEnvironment: ShellEnvironment())
    }

    init(sessionURL: URL, shellEnvironment: ShellEnvironment) {
        self.sessionURL = sessionURL
        self.shellEnvironment = shellEnvironment
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        let url = sessionURL
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let saved = (try? Data(contentsOf: url)).flatMap(SessionCodec.decode) ?? []
            DispatchQueue.main.async {
                guard let self, !self.quitting else { return }
                if saved.isEmpty { self.createWindow(SavedWindow()) }
                else { for window in saved { self.createWindow(window) } }
                self.restoring = false
                let pending = self.pendingNewWindows
                self.pendingNewWindows = 0
                for _ in 0..<pending { self.createWindow(SavedWindow()) }
            }
        }
        let shellEnvironment = shellEnvironment
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let environment = shellEnvironment.load()
            DispatchQueue.main.async {
                guard let self, !self.quitting else { return }
                self.environment = environment
                for (_, model) in self.windows.values { model.setEnvironment(environment.values, usedFallback: environment.usedFallback) }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag && !restoring { newWindow() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        prepareForTermination()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        prepareForTermination()
    }

    private func prepareForTermination() {
        guard !quitting else { return }
        quitting = true
        saveTask?.cancel()
        shellEnvironment.stop()
        if !restoring { save() }
        for (_, model) in windows.values { model.stop() }
        saveQueue.sync {}
    }

    func newWindow() {
        guard !quitting else { return }
        if restoring { pendingNewWindows += 1 }
        else { createWindow(SavedWindow()) }
    }

    private func createWindow(_ state: SavedWindow) {
        let model = WindowModel(state: state, environment: environment?.values, environmentWarning: environment?.usedFallback ?? false)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 500, height: 500)
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.delegate = self
        window.title = title(for: state)
        if let frame = state.frame { window.setFrame(NSRectFromString(frame), display: false) }
        else { window.center() }
        windows[state.id] = (window, model)
        windowOrder.append(state.id)
        model.changed = { [weak self, weak window, weak model] in
            guard let self, let window, let model else { return }
            window.title = self.title(for: model.state)
            self.scheduleSave()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        scheduleSave()
    }

    private func title(for state: SavedWindow) -> String {
        state.status.isEmpty ? "Standard Otter" : "Standard Otter: \(state.status)"
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let id = windows.first(where: { $0.value.0 === window })?.key,
              let (_, model) = windows[id] else { return }
        model.stop()
        if !quitting {
            windows.removeValue(forKey: id)
            windowOrder.removeAll { $0 == id }
            scheduleSave()
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let id = windows.first(where: { $0.value.0 === window })?.key else { return }
        windowOrder.removeAll { $0 == id }
        windowOrder.append(id)
        scheduleSave()
    }

    func windowDidMove(_ notification: Notification) { scheduleSave() }
    func windowDidResize(_ notification: Notification) { scheduleSave() }

    private func scheduleSave() {
        guard !restoring && !quitting else { return }
        saveTask?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.save() }
        saveTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: task)
    }

    private func save() {
        let saved = windowOrder.compactMap { id -> SavedWindow? in
            guard let (window, model) = windows[id] else { return nil }
            var state = model.state
            state.frame = NSStringFromRect(window.frame)
            return state
        }
        let url = sessionURL
        writeTask?.cancel()
        let task = DispatchWorkItem {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try SessionCodec.encode(saved).write(to: url, options: .atomic)
            } catch { NSLog("Could not save session: %@", error.localizedDescription) }
        }
        writeTask = task
        saveQueue.async(execute: task)
    }
}
