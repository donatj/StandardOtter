import XCTest
import Darwin
@testable import StandardOtter

final class ProcessRunnerTests: XCTestCase {
    func testCommandCanReceiveAlarmSignal() {
        let done = expectation(description: "alarm delivered")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment, timeout: 4)
        let script = "$SIG{ALRM} = sub { print 'alarm'; exit 0 }; alarm 1; sleep 6; exit 1"
        runner.run(executable: "/usr/bin/perl", arguments: ["perl", "-e", script], input: "") { result in
            XCTAssertEqual(result.stdout, "alarm")
            XCTAssertEqual(result.status, "OK")
            done.fulfill()
        }
        wait(for: [done], timeout: 6)
    }

    func testStoppingDuringLookupCompletesWithoutStartingCommand() {
        let entered = expectation(description: "lookup entered")
        let done = expectation(description: "stopped while starting")
        let release = DispatchSemaphore(value: 0)
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { release.signal(); try? FileManager.default.removeItem(at: marker) }
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment, executableResolver: { command, _ in
            if command != "blocked" { return "/usr/bin/printf" }
            entered.fulfill()
            _ = release.wait(timeout: .now() + 3)
            return "/bin/sh"
        })
        runner.run(command: "blocked -c \"/usr/bin/touch '\(marker.path)'\"", input: "") { result in
            XCTAssertTrue(result.failed)
            XCTAssertTrue(result.stderr.contains("Stopped"))
            done.fulfill()
        }
        wait(for: [entered], timeout: 2)
        runner.stopAll()
        wait(for: [done], timeout: 1)
        let next = expectation(description: "next command is not blocked")
        runner.run(command: "next fresh", input: "") { result in
            XCTAssertEqual(result.stdout, "fresh")
            next.fulfill()
        }
        wait(for: [next], timeout: 1)
        release.signal()
        let checked = expectation(description: "lookup returned")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { checked.fulfill() }
        wait(for: [checked], timeout: 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testTimeoutDuringLookupCompletesWithoutStartingCommand() {
        let entered = expectation(description: "lookup entered")
        let done = expectation(description: "lookup timed out")
        let release = DispatchSemaphore(value: 0)
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { release.signal(); try? FileManager.default.removeItem(at: marker) }
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment, timeout: 0.3, executableResolver: { _, _ in
            entered.fulfill()
            _ = release.wait(timeout: .now() + 3)
            return "/bin/sh"
        })
        runner.run(command: "blocked -c \"/usr/bin/touch '\(marker.path)'\"", input: "") { result in
            XCTAssertTrue(result.failed)
            XCTAssertTrue(result.stderr.contains("Timeout"))
            done.fulfill()
        }
        wait(for: [entered, done], timeout: 2)
        release.signal()
        let checked = expectation(description: "lookup returned")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { checked.fulfill() }
        wait(for: [checked], timeout: 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testCommandUsesWorkingDirectoryAndRelativeExecutable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let executable = root.appendingPathComponent("example")
        try "#!/bin/sh\n/bin/pwd\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        for command in ["./example", "example"] {
            let done = expectation(description: command)
            let runner = ProcessRunner(environment: ["PATH": ".:/usr/bin:/bin"])
            runner.run(command: command, input: "", workingDirectory: root.path) { result in
                let path = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                XCTAssertEqual(URL(fileURLWithPath: path).lastPathComponent, root.lastPathComponent)
                XCTAssertEqual(result.status, "OK")
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
        }
        let pwd = expectation(description: "working directory in environment")
        let runner = ProcessRunner(environment: ["PATH": "/usr/bin:/bin", "PWD": "/incorrect"])
        runner.run(command: "/bin/sh -c 'printf %s \"$PWD\"'", input: "", workingDirectory: root.path) { result in
            XCTAssertEqual(result.stdout, root.path)
            pwd.fulfill()
        }
        wait(for: [pwd], timeout: 3)
    }

    func testHomeRelativeWorkingDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let child = root.appendingPathComponent("child")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        for path in ["child", "~/child"] {
            let done = expectation(description: path)
            let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
            runner.run(command: "/bin/pwd", input: "", workingDirectory: path, homeDirectory: root.path) { result in
                let output = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                XCTAssertEqual(URL(fileURLWithPath: output).lastPathComponent, "child")
                XCTAssertEqual(result.status, "OK")
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
        }
    }

    func testPathSkipsDirectoriesNamedLikeCommands() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("first")
        let second = root.appendingPathComponent("second")
        try FileManager.default.createDirectory(at: first.appendingPathComponent("example"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        let executable = second.appendingPathComponent("example")
        try "#!/bin/sh\nprintf found\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let done = expectation(description: "command found")
        ProcessRunner(environment: ["PATH": "\(first.path):\(second.path)"]).run(command: "example", input: "") { result in
            XCTAssertEqual(result.stdout, "found")
            XCTAssertEqual(result.status, "OK")
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
    }

    func testTimeoutStopsLeaderThatChangesProcessGroup() {
        let done = expectation(description: "escaped leader stopped")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment, timeout: 0.4)
        let script = "POSIX::setpgid(0, $ARGV[0]) == 0 or die; print STDOUT 'escaped'; STDOUT->flush; sleep 30"
        runner.run(executable: "/usr/bin/perl", arguments: ["perl", "-MPOSIX", "-MIO::Handle", "-e", script, "\(getpgrp())"], input: "") { result in
            XCTAssertEqual(result.stdout, "escaped")
            XCTAssertTrue(result.stderr.contains("Timeout"))
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
    }
    func testLargeInputAndBothOutputStreams() {
        let done = expectation(description: "command finished")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        let input = String(repeating: "hello world\n", count: 20_000)
        runner.run(command: "/bin/sh -c 'cat; printf problem >&2; exit 7'", input: input) { result in
            XCTAssertEqual(result.stdout, input)
            XCTAssertEqual(result.stderr, "problem")
            XCTAssertEqual(result.status, "Exit Code: 7")
            XCTAssertTrue(result.failed)
            done.fulfill()
        }
        wait(for: [done], timeout: 8)
    }

    func testBlankCommandUsesCat() {
        let done = expectation(description: "cat finished")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        runner.run(command: "", input: "snow 🦦\n") { result in
            XCTAssertEqual(result.stdout, "snow 🦦\n")
            XCTAssertEqual(result.status, "OK")
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testMissingCommandReportsAnError() {
        let done = expectation(description: "missing command")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        runner.run(command: "standard-otter-command-that-does-not-exist", input: "") { result in
            XCTAssertTrue(result.failed)
            XCTAssertTrue(result.stderr.contains("Command not found"))
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testStoppingARunStopsItsProcessGroup() {
        let done = expectation(description: "stopped")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        runner.run(command: "/bin/sh -c 'sleep 30 & wait'", input: "") { result in
            XCTAssertTrue(result.failed)
            done.fulfill()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { runner.stopAll() }
        wait(for: [done], timeout: 3)
    }

    func testLimitsLargeOutputOnBothStreams() {
        for (command, stream) in [("/usr/bin/yes", "Standard output"),
                                  ("/bin/sh -c 'exec /usr/bin/yes >&2'", "Standard error")] {
            let done = expectation(description: "output limit")
            let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment, outputLimit: 4096)
            runner.run(command: command, input: "") { result in
                XCTAssertTrue(result.failed)
                XCTAssertEqual(result.status, "Runtime Error")
                XCTAssertTrue(result.stderr.contains("\(stream) exceeded the 4096 bytes limit."))
                XCTAssertLessThanOrEqual(result.stdout.utf8.count, 4096)
                XCTAssertLessThanOrEqual(result.stderr.utf8.count, 4096 + 100)
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
        }
    }

    func testAcceptsOutputExactlyAtLimit() {
        let done = expectation(description: "output at limit")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment, outputLimit: 4096)
        runner.run(command: "/usr/bin/head -c 4096 /dev/zero", input: "") { result in
            XCTAssertEqual(result.stdout.utf8.count, 4096)
            XCTAssertEqual(result.status, "OK")
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
    }

    func testCommandCanCloseStdinBeforeReadingLargeInput() {
        let done = expectation(description: "command closed stdin")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        runner.run(command: "/bin/sh -c 'exit 0'", input: String(repeating: "x", count: 1_000_000)) { result in
            XCTAssertEqual(result.status, "OK")
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
    }

    func testOverlappingRunDoesNotKeepEarlierStdinOpen() {
        let earlier = expectation(description: "earlier run receives EOF")
        let later = expectation(description: "later run finishes")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        let input = String(repeating: "x", count: 1_000_000)
        runner.run(command: "/bin/sh -c 'sleep 0.2; cat'", input: input) { result in
            XCTAssertEqual(result.stdout, input)
            XCTAssertEqual(result.status, "OK")
            earlier.fulfill()
        }
        runner.run(command: "/bin/sleep 4", input: "") { result in
            XCTAssertEqual(result.status, "OK")
            later.fulfill()
        }
        wait(for: [earlier], timeout: 3)
        wait(for: [later], timeout: 5)
    }

    func testCleansUpBackgroundChildrenAfterLeaderExits() {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: marker) }
        let done = expectation(description: "leader exited")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        runner.run(command: "/bin/sh -c \"(sleep 1; /usr/bin/touch '\(marker.path)') >/dev/null 2>&1 &\"", input: "") { result in
            XCTAssertEqual(result.status, "OK")
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
        let afterChild = expectation(description: "background child would have finished")
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.3) { afterChild.fulfill() }
        wait(for: [afterChild], timeout: 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testReadsOutputFromChildrenBeforeCleanup() {
        let done = expectation(description: "child output")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        runner.run(command: "/bin/sh -c '(sleep 0.2; printf child) &'", input: "") { result in
            XCTAssertEqual(result.stdout, "child")
            XCTAssertEqual(result.status, "OK")
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
    }

    func testTimeoutStopsProcessGroup() {
        let done = expectation(description: "timeout")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        runner.run(command: "/bin/sh -c 'sleep 30 & wait'", input: "") { result in
            XCTAssertTrue(result.failed)
            XCTAssertTrue(result.stderr.contains("Timeout"))
            done.fulfill()
        }
        wait(for: [done], timeout: 8)
    }
}
