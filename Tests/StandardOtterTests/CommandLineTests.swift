import XCTest
@testable import StandardOtter

final class CommandLineTests: XCTestCase {
    func testArgumentsAndQuotedWhitespace() throws {
        XCTAssertEqual(try CommandLineParser.parse("grep \"hello world\" 'a b' x\\ y ''"), ["grep", "hello world", "a b", "x y", ""])
    }
    func testOperatorsAreLiteralArguments() throws {
        XCTAssertEqual(try CommandLineParser.parse("cat | wc > file"), ["cat", "|", "wc", ">", "file"])
    }
    func testUnfinishedInputIsAnError() {
        XCTAssertThrowsError(try CommandLineParser.parse("grep 'unfinished"))
        XCTAssertThrowsError(try CommandLineParser.parse("grep trailing\\"))
    }
}
