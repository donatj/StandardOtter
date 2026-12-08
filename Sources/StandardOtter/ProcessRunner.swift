import Foundation
import Darwin

struct RunResult {
    var stdout: String
    var stderr: String
    var status: String
    var failed: Bool
}

/// Owns every process group started by one window.
final class ProcessRunner {
    private let lock = NSLock()
    private struct Run { var pid: pid_t; var timedOut = false }
    private var runs: [UUID: Run] = [:]
    private let environment: [String: String]

    init(environment: [String: String]) { self.environment = environment }

    func stopAll() {
        lock.lock()
        for run in runs.values { _ = killpg(run.pid, SIGKILL) }
        lock.unlock()
    }

    func run(command: String, input: String, completion: @escaping (RunResult) -> Void) {
        let arguments: [String]
        do {
            let parsed = try CommandLineParser.parse(command)
            arguments = parsed.isEmpty ? ["cat"] : parsed
        } catch {
            completion(RunResult(stdout: "", stderr: error.localizedDescription, status: "Runtime Error", failed: true))
            return
        }
        guard let executable = resolve(arguments[0]) else {
            completion(RunResult(stdout: "", stderr: "Command not found: \(arguments[0])", status: "Runtime Error", failed: true))
            return
        }
        var inputPipe: [Int32] = [0, 0]
        var outputPipe: [Int32] = [0, 0]
        var errorPipe: [Int32] = [0, 0]
        guard pipe(&inputPipe) == 0 else { completion(failure("Could not create input pipe.")); return }
        guard pipe(&outputPipe) == 0 else {
            close(inputPipe[0]); close(inputPipe[1]); completion(failure("Could not create output pipe.")); return
        }
        guard pipe(&errorPipe) == 0 else {
            for fd in inputPipe + outputPipe { close(fd) }
            completion(failure("Could not create error pipe.")); return
        }
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        posix_spawn_file_actions_adddup2(&actions, inputPipe[0], STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, outputPipe[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, errorPipe[1], STDERR_FILENO)
        for fd in inputPipe + outputPipe + errorPipe { posix_spawn_file_actions_addclose(&actions, fd) }
        var defaultSignals = sigset_t()
        sigemptyset(&defaultSignals)
        sigaddset(&defaultSignals, SIGPIPE)
        posix_spawnattr_setsigdefault(&attributes, &defaultSignals)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF))
        posix_spawnattr_setpgroup(&attributes, 0)
        var pid: pid_t = 0
        let argv = arguments.map { strdup($0) } + [nil]
        let env = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for value in argv + env { free(value) } }
        let error = posix_spawn(&pid, executable, &actions, &attributes, argv, env)
        close(inputPipe[0]); close(outputPipe[1]); close(errorPipe[1])
        guard error == 0 else {
            close(inputPipe[1]); close(outputPipe[0]); close(errorPipe[0])
            completion(failure("Could not start command: \(String(cString: strerror(error)))")); return
        }
        let id = UUID()
        lock.lock(); runs[id] = Run(pid: pid); lock.unlock()
        let output = FileHandle(fileDescriptor: outputPipe[0], closeOnDealloc: true)
        let errors = FileHandle(fileDescriptor: errorPipe[0], closeOnDealloc: true)
        let stdin = FileHandle(fileDescriptor: inputPipe[1], closeOnDealloc: true)
        let reads = DispatchGroup()
        let resultLock = NSLock()
        var outData = Data()
        var errData = Data()
        reads.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = output.readDataToEndOfFile()
            resultLock.lock(); outData = data; resultLock.unlock(); reads.leave()
        }
        reads.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = errors.readDataToEndOfFile()
            resultLock.lock(); errData = data; resultLock.unlock(); reads.leave()
        }
        DispatchQueue.global(qos: .userInitiated).async {
            // A command may close stdin before reading it. Ignore that write error.
            try? stdin.write(contentsOf: Data(input.utf8))
            try? stdin.close()
        }
        let timer = DispatchWorkItem { [weak self] in
            self?.lock.lock()
            if self?.runs[id] != nil {
                self?.runs[id]?.timedOut = true
                _ = killpg(pid, SIGKILL)
            }
            self?.lock.unlock()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timer)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
            reads.wait()
            lock.lock()
            let finished = runs.removeValue(forKey: id)
            lock.unlock()
            timer.cancel()
            guard let finished else { return }
            let code = (status & 0x7f) == 0 ? Int((status >> 8) & 0xff) : 128 + Int(status & 0x7f)
            resultLock.lock(); let out = outData; let err = errData; resultLock.unlock()
            let result = finished.timedOut
                ? RunResult(stdout: "", stderr: "standard otter runtime error: Timeout", status: "Runtime Error", failed: true)
                : RunResult(stdout: String(decoding: out, as: UTF8.self), stderr: String(decoding: err, as: UTF8.self), status: code == 0 ? "OK" : "Exit Code: \(code)", failed: code != 0)
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func failure(_ message: String) -> RunResult {
        RunResult(stdout: "", stderr: message, status: "Runtime Error", failed: true)
    }

    private func resolve(_ command: String) -> String? {
        if command.contains("/") { return access(command, X_OK) == 0 ? command : nil }
        for directory in (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":", omittingEmptySubsequences: false) {
            let path = "\(directory.isEmpty ? "." : String(directory))/\(command)"
            if access(path, X_OK) == 0 { return path }
        }
        return nil
    }
}
