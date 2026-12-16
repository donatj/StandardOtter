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
    private struct Run {
        var pid: pid_t?
        var stopped = false
        let deliver: (RunResult) -> Void
    }
    private var runs: [UUID: Run] = [:]
    private let environment: [String: String]
    private let timeout: TimeInterval
    private let outputLimit: Int
    private let executableResolver: ((String, String?) -> String?)?

    init(environment: [String: String], timeout: TimeInterval = 5, outputLimit: Int = 8 * 1024 * 1024,
         executableResolver: ((String, String?) -> String?)? = nil) {
        self.environment = environment
        self.timeout = timeout
        self.outputLimit = outputLimit
        self.executableResolver = executableResolver
    }

    func stopAll() {
        var pending: [Run] = []
        lock.lock()
        for id in Array(runs.keys) {
            guard let run = runs[id] else { continue }
            guard let pid = run.pid else {
                runs.removeValue(forKey: id)
                pending.append(run)
                continue
            }
            runs[id]?.stopped = true
            _ = killpg(pid, SIGKILL)
            _ = kill(pid, SIGKILL)
        }
        lock.unlock()
        for run in pending { run.deliver(failure("standard otter runtime error: Stopped")) }
    }

    func run(command: String, input: String, workingDirectory: String? = nil, homeDirectory: String? = nil,
             completion: @escaping (RunResult) -> Void) {
        let (id, deadline) = register(completionQueue: .main, completion: completion)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            guard isStarting(id) else { return }
            let arguments: [String]
            do {
                let parsed = try CommandLineParser.parse(command)
                arguments = parsed.isEmpty ? ["cat"] : parsed
            } catch {
                finishStarting(id, result: failure(error.localizedDescription))
                return
            }
            guard isStarting(id) else { return }
            let directory = homeDirectory.map { WorkingDirectory.resolve(workingDirectory, home: $0) } ?? workingDirectory
            guard isStarting(id) else { return }
            guard let executable = resolve(arguments[0], workingDirectory: directory) else {
                finishStarting(id, result: failure("Command not found: \(arguments[0])"))
                return
            }
            spawn(id: id, deadline: deadline, executable: executable, arguments: arguments,
                  input: input, workingDirectory: directory)
        }
    }

    func run(executable: String, arguments: [String], input: String, workingDirectory: String? = nil,
             completionQueue: DispatchQueue = .main, completion: @escaping (RunResult) -> Void) {
        let (id, deadline) = register(completionQueue: completionQueue, completion: completion)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            spawn(id: id, deadline: deadline, executable: executable, arguments: arguments,
                  input: input, workingDirectory: workingDirectory)
        }
    }

    private func register(completionQueue: DispatchQueue, completion: @escaping (RunResult) -> Void) -> (UUID, TimeInterval) {
        let id = UUID()
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        let run = Run(pid: nil, deliver: { result in completionQueue.async { completion(result) } })
        lock.lock(); runs[id] = run; lock.unlock()
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self else { return }
            self.finishStarting(id, result: self.failure("standard otter runtime error: Timeout"))
        }
        return (id, deadline)
    }

    private func isStarting(_ id: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return runs[id] != nil && runs[id]?.pid == nil
    }

    private func finishStarting(_ id: UUID, result: RunResult) {
        lock.lock()
        let run = runs[id]?.pid == nil ? runs.removeValue(forKey: id) : nil
        lock.unlock()
        run?.deliver(result)
    }

    private func spawn(id: UUID, deadline: TimeInterval, executable: String, arguments: [String],
                       input: String, workingDirectory: String?) {
        guard isStarting(id) else { return }
        var inputPipe: [Int32] = [0, 0]
        var outputPipe: [Int32] = [0, 0]
        var errorPipe: [Int32] = [0, 0]
        guard pipe(&inputPipe) == 0 else { finishStarting(id, result: failure("Could not create input pipe.")); return }
        guard pipe(&outputPipe) == 0 else {
            close(inputPipe[0]); close(inputPipe[1])
            finishStarting(id, result: failure("Could not create output pipe.")); return
        }
        guard pipe(&errorPipe) == 0 else {
            for fd in inputPipe + outputPipe { close(fd) }
            finishStarting(id, result: failure("Could not create error pipe.")); return
        }
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        if let workingDirectory {
            let error = posix_spawn_file_actions_addchdir(&actions, workingDirectory)
            if error != 0 {
                for fd in inputPipe + outputPipe + errorPipe { close(fd) }
                finishStarting(id, result: failure("Could not set working directory: \(String(cString: strerror(error)))"))
                return
            }
        }
        posix_spawn_file_actions_adddup2(&actions, inputPipe[0], STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, outputPipe[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, errorPipe[1], STDERR_FILENO)
        for fd in inputPipe + outputPipe + errorPipe { posix_spawn_file_actions_addclose(&actions, fd) }
        var defaultSignals = sigset_t()
        sigemptyset(&defaultSignals)
        sigaddset(&defaultSignals, SIGPIPE)
        posix_spawnattr_setsigdefault(&attributes, &defaultSignals)
        var unblockedSignals = sigset_t()
        sigemptyset(&unblockedSignals)
        posix_spawnattr_setsigmask(&attributes, &unblockedSignals)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF |
                                                   POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attributes, 0)
        var pid: pid_t = 0
        let argv = arguments.map { strdup($0) } + [nil]
        var runEnvironment = environment
        if let workingDirectory { runEnvironment["PWD"] = workingDirectory }
        let env = runEnvironment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for value in argv + env { free(value) } }
        guard isStarting(id) else {
            for fd in inputPipe + outputPipe + errorPipe { close(fd) }
            return
        }
        let error = posix_spawn(&pid, executable, &actions, &attributes, argv, env)
        close(inputPipe[0]); close(outputPipe[1]); close(errorPipe[1])
        guard error == 0 else {
            close(inputPipe[1]); close(outputPipe[0]); close(errorPipe[0])
            finishStarting(id, result: failure("Could not start command: \(String(cString: strerror(error)))"))
            return
        }
        lock.lock()
        let run = runs[id]
        if run != nil { runs[id]?.pid = pid }
        lock.unlock()
        guard let run else {
            _ = killpg(pid, SIGKILL)
            _ = kill(pid, SIGKILL)
            close(inputPipe[1]); close(outputPipe[0]); close(errorPipe[0])
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
            return
        }
        let result = collect(pid: pid, id: id, input: Data(input.utf8), deadline: deadline,
                             inputFD: inputPipe[1], outputFD: outputPipe[0], errorFD: errorPipe[0])
        run.deliver(result)
    }

    private func collect(pid: pid_t, id: UUID, input: Data, deadline: TimeInterval,
                         inputFD: Int32, outputFD: Int32, errorFD: Int32) -> RunResult {
        var descriptors = [
            pollfd(fd: outputFD, events: Int16(POLLIN), revents: 0),
            pollfd(fd: errorFD, events: Int16(POLLIN), revents: 0),
            pollfd(fd: inputFD, events: Int16(POLLOUT), revents: 0)
        ]
        var pipeSetupFailed = false
        for descriptor in descriptors {
            let flags = fcntl(descriptor.fd, F_GETFL)
            if flags < 0 || fcntl(descriptor.fd, F_SETFL, flags | O_NONBLOCK) < 0 {
                pipeSetupFailed = true
            }
        }
        if fcntl(inputFD, F_SETNOSIGPIPE, 1) < 0 { pipeSetupFailed = true }
        defer { for descriptor in descriptors where descriptor.fd >= 0 { close(descriptor.fd) } }
        if input.isEmpty { close(descriptors[2].fd); descriptors[2].fd = -1 }

        var output = Data()
        var errors = Data()
        var offset = 0
        var exited = false
        var failureMessage: String? = pipeSetupFailed ? "Could not configure command pipes." : nil
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)

        while failureMessage == nil {
            lock.lock()
            let stopped = runs[id]?.stopped ?? true
            lock.unlock()
            if stopped { break }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 { failureMessage = "Timeout"; break }
            if !exited {
                var info = siginfo_t()
                let result = waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT)
                if result == -1 && errno != EINTR { failureMessage = "Could not wait for command."; break }
                if result == 0 && info.si_pid == pid { exited = true }
            }
            if exited && descriptors[0].fd < 0 && descriptors[1].fd < 0 { break }
            let pollTimeout = Int32(max(1, min(100, Int(remaining * 1000))))
            let result = poll(&descriptors, nfds_t(descriptors.count), pollTimeout)
            if result < 0 {
                if errno == EINTR { continue }
                failureMessage = "Could not read command output."
                break
            }
            for index in 0..<2 where descriptors[index].fd >= 0 && descriptors[index].revents != 0 {
                let count = Darwin.read(descriptors[index].fd, &buffer, buffer.count)
                guard count > 0 else {
                    if count == 0 || (errno != EAGAIN && errno != EINTR) {
                        close(descriptors[index].fd); descriptors[index].fd = -1
                    }
                    continue
                }
                let available = outputLimit - (index == 0 ? output.count : errors.count)
                let kept = min(count, max(0, available))
                if index == 0 { output.append(contentsOf: buffer.prefix(kept)) }
                else { errors.append(contentsOf: buffer.prefix(kept)) }
                if kept < count {
                    let limit = outputLimit.isMultiple(of: 1024 * 1024)
                        ? "\(outputLimit / 1024 / 1024) MiB" : "\(outputLimit) bytes"
                    let stream = index == 0 ? "Standard output" : "Standard error"
                    failureMessage = "\(stream) exceeded the \(limit) limit."
                    break
                }
            }
            if failureMessage != nil { break }
            if descriptors[2].fd >= 0 && descriptors[2].revents != 0 {
                let count = input.withUnsafeBytes { bytes in
                    Darwin.write(descriptors[2].fd, bytes.baseAddress!.advanced(by: offset), min(64 * 1024, input.count - offset))
                }
                if count > 0 { offset += count }
                if offset == input.count || (count < 0 && errno != EAGAIN && errno != EINTR) {
                    close(descriptors[2].fd); descriptors[2].fd = -1
                }
            }
        }

        // Keep the leader waitable until its group is cleaned up. Its PID cannot be reused yet.
        lock.lock()
        runs.removeValue(forKey: id)
        _ = killpg(pid, SIGKILL)
        _ = kill(pid, SIGKILL)
        lock.unlock()
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        let stdout = String(decoding: output, as: UTF8.self)
        let stderr = String(decoding: errors, as: UTF8.self)
        if let failureMessage {
            let separator = stderr.isEmpty || stderr.hasSuffix("\n") ? "" : "\n"
            return RunResult(stdout: stdout, stderr: stderr + separator + "standard otter runtime error: \(failureMessage)",
                             status: "Runtime Error", failed: true)
        }
        let code = (status & 0x7f) == 0 ? Int((status >> 8) & 0xff) : 128 + Int(status & 0x7f)
        return RunResult(stdout: stdout, stderr: stderr, status: code == 0 ? "OK" : "Exit Code: \(code)", failed: code != 0)
    }

    private func failure(_ message: String) -> RunResult {
        RunResult(stdout: "", stderr: message, status: "Runtime Error", failed: true)
    }

    private func resolve(_ command: String, workingDirectory: String?) -> String? {
        if let executableResolver { return executableResolver(command, workingDirectory) }
        func isExecutableFile(_ path: String) -> Bool {
            var info = stat()
            return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG && access(path, X_OK) == 0
        }
        func absolute(_ path: String) -> String {
            guard let workingDirectory, !path.hasPrefix("/") else { return path }
            return (workingDirectory as NSString).appendingPathComponent(path)
        }
        if command.contains("/") {
            let path = absolute(command)
            return isExecutableFile(path) ? path : nil
        }
        for directory in (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":", omittingEmptySubsequences: false) {
            let path = absolute("\(directory.isEmpty ? "." : String(directory))/\(command)")
            if isExecutableFile(path) { return path }
        }
        return nil
    }
}
