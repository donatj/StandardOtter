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
}

@MainActor
final class WindowModel: ObservableObject {
    @Published var state: SavedWindow
    @Published var waiting = false
    private let runner: ProcessRunner
    private var work: DispatchWorkItem?
    private var generation = 0
    var changed: (() -> Void)?

    init(state: SavedWindow, environment: [String: String]) {
        self.state = state
        self.runner = ProcessRunner(environment: environment)
    }

    func inputChanged(_ text: String) {
        guard state.input != text else { return }
        state.input = text
        generation += 1
        let runID = generation
        work?.cancel()
        waiting = true
        changed?()
        let task = DispatchWorkItem { [weak self] in self?.startRun(runID: runID) }
        work = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: task)
    }

    func runNow() {
        work?.cancel()
        work = nil
        generation += 1
        waiting = true
        startRun(runID: generation)
    }

    private func startRun(runID: Int) {
        if state.stopPrevious { runner.stopAll() }
        runner.run(command: state.command, input: state.input) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.generation == runID else { return }
                self.state.stdout = result.stdout
                self.state.stderr = result.stderr
                self.state.status = result.status
                self.state.failed = result.failed
                self.waiting = false
                self.changed?()
            }
        }
    }

    func stop() { work?.cancel(); generation += 1; runner.stopAll() }
}

final class ShellEnvironment: @unchecked Sendable {
    private let initial: [String: String]
    private let timeout: TimeInterval
    private let runner: ProcessRunner
    private let lock = NSLock()
    private var stopped = false

    init(initial: [String: String] = ProcessInfo.processInfo.environment, timeout: TimeInterval = 5) {
        self.initial = initial
        self.timeout = timeout
        self.runner = ProcessRunner(environment: initial, timeout: timeout)
    }

    func stop() {
        lock.lock()
        stopped = true
        runner.stopAll()
        lock.unlock()
    }

    func load() -> [String: String] {
        let marker = "STANDARD_OTTER_ENV_" + UUID().uuidString
        let command = "if [ -f ~/.zshrc ]; then source ~/.zshrc; fi; printf '\\0%s\\0' '\(marker)'; /usr/bin/env -0"
        let done = DispatchSemaphore(value: 0)
        var result: RunResult?
        lock.lock()
        guard !stopped else { lock.unlock(); return initial }
        runner.run(executable: "/bin/zsh", arguments: ["/bin/zsh", "--login", "-c", command], input: "",
                   completionQueue: .global()) { value in
            result = value
            done.signal()
        }
        lock.unlock()
        guard done.wait(timeout: .now() + timeout + 1) == .success else {
            runner.stopAll()
            return initial
        }
        guard let result, !result.failed else { return initial }
        let data = Data(result.stdout.utf8)
        // Startup files may print text before the environment.
        let delimiter = Data("\0\(marker)\0".utf8)
        guard let start = data.range(of: delimiter)?.upperBound else { return initial }
        var environment = initial
        for entry in String(decoding: data[start...], as: UTF8.self).split(separator: "\0") {
            guard let separator = entry.firstIndex(of: "=") else { continue }
            let key = String(entry[..<separator])
            if !key.isEmpty && key != "_" { environment[key] = String(entry[entry.index(after: separator)...]) }
        }
        return environment
    }
}
