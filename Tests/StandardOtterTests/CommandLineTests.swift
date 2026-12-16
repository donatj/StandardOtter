import XCTest
@testable import StandardOtter

final class CommandLineTests: XCTestCase {
    func testArgumentsAndQuotedWhitespace() throws {
        XCTAssertEqual(try CommandLineParser.parse("grep \"hello world\" 'a b' x\\ y ''"), ["grep", "hello world", "a b", "x y", ""])
    }
    func testOperatorsAreLiteralArguments() throws {
        XCTAssertEqual(try CommandLineParser.parse("cat | wc > file"), ["cat", "|", "wc", ">", "file"])
    }
    func testBackslashesInsideDoubleQuotes() throws {
        XCTAssertEqual(try CommandLineParser.parse(#"grep "\." "say \"hi\"" "a\\b""#),
                       ["grep", #"\."#, #"say "hi""#, #"a\b"#])
    }
    func testAdjacentQuotedPartsAndEscapes() throws {
        let command = #"pre" quoted"' tail' a\|b 'a\b' """#
        XCTAssertEqual(try CommandLineParser.parse(command), ["pre quoted tail", "a|b", #"a\b"#, ""])
    }
    func testUnfinishedInputIsAnError() {
        XCTAssertThrowsError(try CommandLineParser.parse("grep 'unfinished"))
        XCTAssertThrowsError(try CommandLineParser.parse("grep trailing\\"))
    }
}
