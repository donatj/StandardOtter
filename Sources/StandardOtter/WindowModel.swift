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

struct RunState {
    private(set) var generation = 0
    private(set) var waiting = false

    func requesting() -> RunState {
        RunState(generation: generation + 1, waiting: true)
    }

    func finishing(_ id: Int) -> RunState? {
        guard id == generation else { return nil }
        return RunState(generation: generation, waiting: false)
    }

    func stopping() -> RunState {
        RunState(generation: generation + 1, waiting: false)
    }
}

enum WorkingDirectory {
    static func resolve(_ value: String?, home: String) -> String {
        guard let value, !value.isEmpty else { return home }
        let path = (value as NSString).expandingTildeInPath
        if path.hasPrefix("/") { return (path as NSString).standardizingPath }
        return ((home as NSString).appendingPathComponent(path) as NSString).standardizingPath
    }
}

private struct RunRequest {
    let id: Int
    let command: String
    let input: String
    let directory: String
    let stopPrevious: Bool
}

@MainActor
final class WindowModel: ObservableObject {
    @Published var state: SavedWindow
    @Published private var runState = RunState()
    @Published private(set) var environmentWarning: Bool
    var waiting: Bool { runState.waiting }
    private var runner: ProcessRunner?
    private var work: DispatchWorkItem?
    private var pendingRuns: [RunRequest] = []
    var changed: (() -> Void)?

    init(state: SavedWindow, environment: [String: String]?, environmentWarning: Bool = false) {
        self.state = state
        self.environmentWarning = environmentWarning
        self.runner = environment.map { ProcessRunner(environment: $0) }
    }

    func setEnvironment(_ environment: [String: String], usedFallback: Bool = false) {
        guard runner == nil else { return }
        runner = ProcessRunner(environment: environment)
        environmentWarning = usedFallback
        let requests = pendingRuns
        pendingRuns.removeAll()
        for request in requests { execute(request) }
    }

    func inputChanged(_ text: String) {
        guard state.input != text else { return }
        state.input = text
        runState = runState.requesting()
        let runID = runState.generation
        work?.cancel()
        changed?()
        let task = DispatchWorkItem { [weak self] in self?.startRun(runID: runID) }
        work = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: task)
    }

    func runNow() {
        work?.cancel()
        work = nil
        runState = runState.requesting()
        startRun(runID: runState.generation)
    }

    private func startRun(runID: Int) {
        let request = RunRequest(id: runID, command: state.command, input: state.input,
                                 directory: WorkingDirectory.resolve(state.workingDirectory, home: NSHomeDirectory()),
                                 stopPrevious: state.stopPrevious)
        guard runner != nil else { pendingRuns.append(request); return }
        execute(request)
    }

    private func execute(_ request: RunRequest) {
        guard let runner else { return }
        if request.stopPrevious { runner.stopAll() }
        runner.run(command: request.command, input: request.input, workingDirectory: request.directory) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, let next = self.runState.finishing(request.id) else { return }
                self.state = self.state.applying(result)
                self.runState = next
                self.changed?()
            }
        }
    }

    func stop() { work?.cancel(); pendingRuns.removeAll(); runState = runState.stopping(); runner?.stopAll() }
}
