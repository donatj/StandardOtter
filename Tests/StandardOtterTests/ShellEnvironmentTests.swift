import Foundation
import XCTest
@testable import StandardOtter

final class ShellEnvironmentTests: XCTestCase {
    func testStopBeforeLoadPreventsShellStartup() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "/usr/bin/touch \"$HOME/started\"\n".write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let initial = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        let loader = ShellEnvironment(initial: initial, shell: "/bin/zsh")
        loader.stop()
        XCTAssertEqual(loader.load().values, initial)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("started").path))
    }

    func testStopTerminatesShellStartup() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "/usr/bin/touch \"$HOME/started\"\nsleep 30\n".write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let loader = ShellEnvironment(initial: ["HOME": home.path, "PATH": "/usr/bin:/bin"], shell: "/bin/zsh")
        let done = expectation(description: "shell stopped")
        DispatchQueue.global().async { _ = loader.load(); done.fulfill() }
        let started = expectation(description: "shell started")
        DispatchQueue.global().async {
            for _ in 0..<100 {
                if FileManager.default.fileExists(atPath: home.appendingPathComponent("started").path) { started.fulfill(); return }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        wait(for: [started], timeout: 3)
        loader.stop()
        wait(for: [done], timeout: 3)
    }
    func testLoadsShellPathAndRunsCommandWithFinderEnvironment() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("Standard Otter " + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let bin = home.appendingPathComponent("custom-bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try "printf 'PATH=misleading startup output\\n'\n".write(to: home.appendingPathComponent(".zprofile"), atomically: true, encoding: .utf8)
        try """
        printf 'shell startup output\\n'
        export PATH="$HOME/custom-bin:$PATH"
        export OTTER_TEST_VALUE='line one
        line=two'
        """.write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let php = bin.appendingPathComponent("php")
        try "#!/bin/sh\nprintf 'found php'\n".write(to: php, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: php.path)

        let initial = ["HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "SHELL": "/bin/zsh"]
        let environment = ShellEnvironment(initial: initial, shell: "/bin/zsh").load().values
        XCTAssertEqual(environment["PATH"]?.split(separator: ":").first.map(String.init), bin.path)
        XCTAssertEqual(environment["OTTER_TEST_VALUE"], "line one\nline=two")

        let done = expectation(description: "command found on shell path")
        ProcessRunner(environment: environment).run(command: "php", input: "") { result in
            XCTAssertEqual(result.stdout, "found php")
            XCTAssertEqual(result.status, "OK")
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testTimesOutWhenShellChildKeepsOutputOpen() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "(sleep 1; /usr/bin/touch \"$HOME/leaked\") &\n".write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let initial = ["HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(ShellEnvironment(initial: initial, timeout: 0.3, shell: "/bin/zsh").load().values, initial)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 2)
        let afterChild = expectation(description: "background child would have finished")
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.3) { afterChild.fulfill() }
        wait(for: [afterChild], timeout: 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("leaked").path))
    }

    func testFallsBackToInitialEnvironmentIfShellExits() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "exit 2\n".write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let initial = ["HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        let result = ShellEnvironment(initial: initial, shell: "/bin/zsh").load()
        XCTAssertEqual(result.values, initial)
        XCTAssertTrue(result.usedFallback)
    }

    func testUsesZdotdirAndPreservesUnsets() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let zdot = home.appendingPathComponent("settings")
        try FileManager.default.createDirectory(at: zdot, withIntermediateDirectories: true)
        try "unset OTTER_INHERITED\nexport OTTER_CUSTOM_ZDOTDIR=yes\n".write(to: zdot.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let initial = ["HOME": home.path, "ZDOTDIR": zdot.path, "PATH": "/usr/bin:/bin", "OTTER_INHERITED": "present"]
        let environment = ShellEnvironment(initial: initial, shell: "/bin/zsh").load().values
        XCTAssertNil(environment["OTTER_INHERITED"])
        XCTAssertEqual(environment["OTTER_CUSTOM_ZDOTDIR"], "yes")
    }

    func testLoadsSelectedBashShell() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "export OTTER_BASH_PROFILE=loaded\n".write(to: home.appendingPathComponent(".bash_profile"), atomically: true, encoding: .utf8)
        let initial = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        let environment = ShellEnvironment(initial: initial, shell: "/bin/bash").load().values
        XCTAssertEqual(environment["OTTER_BASH_PROFILE"], "loaded")
    }

    func testLoadsSelectedTcshShell() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "setenv OTTER_TCSH_LOGIN loaded\n".write(to: home.appendingPathComponent(".login"), atomically: true, encoding: .utf8)
        let initial = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        let result = ShellEnvironment(initial: initial, shell: "/bin/tcsh").load()
        XCTAssertFalse(result.usedFallback)
        XCTAssertEqual(result.values["OTTER_TCSH_LOGIN"], "loaded")
    }

    func testParsesEnvironmentWithoutStartupNoise() {
        let output = "startup\n\0MARKER\0A=one\0B=line one\nline two\0_=ignored\0"
        XCTAssertEqual(ShellEnvironmentOutput.parse(output, marker: "MARKER"), ["A": "one", "B": "line one\nline two"])
        XCTAssertNil(ShellEnvironmentOutput.parse(output, marker: "missing"))
    }
}
