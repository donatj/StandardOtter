import Foundation
import XCTest
@testable import StandardOtter

final class ShellEnvironmentTests: XCTestCase {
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
        let environment = ShellEnvironment.load(initial: initial)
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

    func testFallsBackToInitialEnvironmentIfShellExits() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "exit 2\n".write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let initial = ["HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        XCTAssertEqual(ShellEnvironment.load(initial: initial), initial)
    }
}
