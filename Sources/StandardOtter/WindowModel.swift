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

enum ShellEnvironment {
    static func load(initial: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        let process = Process()
        process.environment = initial
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        let marker = "STANDARD_OTTER_ENV_" + UUID().uuidString
        process.arguments = ["--login", "-c", "if [ -f ~/.zshrc ]; then source ~/.zshrc; fi; printf '\\0%s\\0' '\(marker)'; /usr/bin/env -0"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return initial }
        let timeout = DispatchWorkItem { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timeout)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeout.cancel()
        // Startup files may print text before the environment.
        let delimiter = Data("\0\(marker)\0".utf8)
        guard process.terminationStatus == 0, let start = data.range(of: delimiter)?.upperBound else { return initial }
        var environment = initial
        for entry in String(decoding: data[start...], as: UTF8.self).split(separator: "\0") {
            guard let separator = entry.firstIndex(of: "=") else { continue }
            let key = String(entry[..<separator])
            if !key.isEmpty && key != "_" { environment[key] = String(entry[entry.index(after: separator)...]) }
        }
        return environment
    }
}
