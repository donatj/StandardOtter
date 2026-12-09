import Darwin
import Foundation

enum ShellEnvironmentOutput {
    static func parse(_ output: String, marker: String) -> [String: String]? {
        let data = Data(output.utf8)
        let delimiter = Data("\0\(marker)\0".utf8)
        guard let start = data.range(of: delimiter)?.upperBound else { return nil }
        var environment: [String: String] = [:]
        for entry in String(decoding: data[start...], as: UTF8.self).split(separator: "\0") {
            guard let separator = entry.firstIndex(of: "=") else { continue }
            let key = String(entry[..<separator])
            guard !key.isEmpty && key != "_" else { continue }
            environment[key] = String(entry[entry.index(after: separator)...])
        }
        return environment
    }
}

enum LoginShellCommand {
    static func arguments(shell: String, marker: String) -> [String] {
        let command = "/usr/bin/printf '\\0%s\\0' '\(marker)'; /usr/bin/env -0"
        let name = (shell as NSString).lastPathComponent
        if name == "csh" || name == "tcsh" { return ["-\(name)", "-i", "-c", command] }
        return [shell, "-l", "-i", "-c", command]
    }
}

struct LoadedEnvironment {
    let values: [String: String]
    let usedFallback: Bool
}

final class ShellEnvironment: @unchecked Sendable {
    private let initial: [String: String]
    private let timeout: TimeInterval
    private let shell: String
    private let runner: ProcessRunner
    private let lock = NSLock()
    private var stopped = false

    init(initial: [String: String] = ProcessInfo.processInfo.environment, timeout: TimeInterval = 5, shell: String? = nil) {
        self.initial = initial
        self.timeout = timeout
        self.shell = shell ?? Self.loginShell()
        self.runner = ProcessRunner(environment: initial, timeout: timeout)
    }

    private static func loginShell() -> String {
        guard let entry = getpwuid(getuid()), let path = entry.pointee.pw_shell, path.pointee != 0 else { return "/bin/zsh" }
        return String(cString: path)
    }

    func stop() {
        lock.lock()
        stopped = true
        runner.stopAll()
        lock.unlock()
    }

    func load() -> LoadedEnvironment {
        let marker = "STANDARD_OTTER_ENV_" + UUID().uuidString
        let done = DispatchSemaphore(value: 0)
        var result: RunResult?
        lock.lock()
        guard !stopped else { lock.unlock(); return LoadedEnvironment(values: initial, usedFallback: true) }
        runner.run(executable: shell, arguments: LoginShellCommand.arguments(shell: shell, marker: marker), input: "",
                   completionQueue: .global()) { value in
            result = value
            done.signal()
        }
        lock.unlock()
        guard done.wait(timeout: .now() + timeout + 1) == .success else {
            runner.stopAll()
            return LoadedEnvironment(values: initial, usedFallback: true)
        }
        guard let result, !result.failed, let environment = ShellEnvironmentOutput.parse(result.stdout, marker: marker) else {
            NSLog("Could not load the login shell environment. Using the inherited environment.")
            return LoadedEnvironment(values: initial, usedFallback: true)
        }
        return LoadedEnvironment(values: environment, usedFallback: false)
    }
}
