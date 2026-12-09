import AppKit
import SwiftUI

struct SavedWindow: Codable, Identifiable {
    var id = UUID()
    var input = ""
    var command = ""
    var stdout = ""
    var stderr = ""
    var status = ""
    var failed = false
    var stopPrevious = false
    var optionsVisible = false
    var frame: String?
    var workingDirectory: String?

    func applying(_ result: RunResult) -> SavedWindow {
        var next = self
        next.stdout = result.stdout
        next.stderr = result.stderr
        next.status = result.status
        next.failed = result.failed
        return next
    }
}

enum WorkingDirectory {
    static func resolve(_ value: String?, home: String) -> String {
        guard let value, !value.isEmpty else { return home }
        if value == "~" { return home }
        let path = value.hasPrefix("~/")
            ? (home as NSString).appendingPathComponent(String(value.dropFirst(2)))
            : (value as NSString).expandingTildeInPath
        if path.hasPrefix("/") { return (path as NSString).standardizingPath }
        return ((home as NSString).appendingPathComponent(path) as NSString).standardizingPath
    }
}

struct RunRequest {
    let id: Int
    let command: String
    let input: String
    let directory: String
    let stopPrevious: Bool
}

struct WindowState {
    private(set) var saved: SavedWindow
    private(set) var generation = 0
    private(set) var waiting = false
    private(set) var environmentReady: Bool
    private(set) var environmentWarning: Bool
    private(set) var pendingRuns: [RunRequest] = []

    init(saved: SavedWindow, environmentReady: Bool, environmentWarning: Bool = false) {
        self.saved = saved
        self.environmentReady = environmentReady
        self.environmentWarning = environmentWarning
    }

    func replacingSaved(_ saved: SavedWindow) -> WindowState {
        var next = self
        next.saved = saved
        return next
    }

    func requesting() -> WindowState {
        var next = self
        next.generation += 1
        next.waiting = true
        return next
    }

    func starting(_ id: Int, directory: String) -> (WindowState, RunRequest?)? {
        guard id == generation else { return nil }
        let request = RunRequest(id: id, command: saved.command, input: saved.input,
                                 directory: directory,
                                 stopPrevious: saved.stopPrevious)
        guard !environmentReady else { return (self, request) }
        var next = self
        next.pendingRuns.append(request)
        return (next, nil)
    }

    func settingEnvironment(usedFallback: Bool) -> (WindowState, [RunRequest])? {
        guard !environmentReady else { return nil }
        var next = self
        next.environmentReady = true
        next.environmentWarning = usedFallback
        next.pendingRuns.removeAll()
        return (next, pendingRuns)
    }

    func finishing(_ id: Int, result: RunResult) -> WindowState? {
        guard id == generation else { return nil }
        var next = self
        next.saved = saved.applying(result)
        next.waiting = false
        return next
    }

    func stopping() -> WindowState {
        var next = self
        next.generation += 1
        next.waiting = false
        next.pendingRuns.removeAll()
        return next
    }
}

@MainActor
final class WindowModel: ObservableObject {
    @Published private var snapshot: WindowState
    var state: SavedWindow {
        get { snapshot.saved }
        set { snapshot = snapshot.replacingSaved(newValue) }
    }
    var waiting: Bool { snapshot.waiting }
    var environmentWarning: Bool { snapshot.environmentWarning }
    private var runner: ProcessRunner?
    var changed: (() -> Void)?

    init(state: SavedWindow, environment: [String: String]?, environmentWarning: Bool = false) {
        self.snapshot = WindowState(saved: state, environmentReady: environment != nil, environmentWarning: environmentWarning)
        self.runner = environment.map { ProcessRunner(environment: $0) }
    }

    func setEnvironment(_ environment: [String: String], usedFallback: Bool = false) {
        guard let (next, requests) = snapshot.settingEnvironment(usedFallback: usedFallback) else { return }
        runner = ProcessRunner(environment: environment)
        snapshot = next
        for request in requests { execute(request) }
    }

    func inputChanged(_ text: String) {
        guard state.input != text else { return }
        var saved = snapshot.saved
        saved.input = text
        let next = snapshot.replacingSaved(saved).requesting()
        snapshot = next
        let runID = next.generation
        changed?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.startRun(runID: runID) }
    }

    func runNow() {
        snapshot = snapshot.requesting()
        startRun(runID: snapshot.generation)
    }

    private func startRun(runID: Int) {
        guard runID == snapshot.generation else { return }
        let directory = WorkingDirectory.resolve(state.workingDirectory, home: NSHomeDirectory())
        guard let (next, request) = snapshot.starting(runID, directory: directory) else { return }
        snapshot = next
        if let request { execute(request) }
    }

    private func execute(_ request: RunRequest) {
        guard let runner else { return }
        if request.stopPrevious { runner.stopAll() }
        runner.run(command: request.command, input: request.input, workingDirectory: request.directory) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, let next = self.snapshot.finishing(request.id, result: result) else { return }
                self.snapshot = next
                self.changed?()
            }
        }
    }

    func stop() { snapshot = snapshot.stopping(); runner?.stopAll() }
}
