import Foundation

enum CommandLineError: LocalizedError {
    case unfinishedQuote
    case unfinishedEscape

    var errorDescription: String? {
        switch self {
        case .unfinishedQuote: return "The command has an unfinished quote."
        case .unfinishedEscape: return "The command ends with an unfinished escape."
        }
    }
}

/// Split arguments without running a shell or interpreting shell operators.
enum CommandLineParser {
    static func parse(_ source: String) throws -> [String] {
        var arguments: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false
        var started = false
        for character in source {
            if escaped {
                if quote == "\"" && character != "\"" && character != "\\" {
                    current.append("\\")
                }
                current.append(character)
                escaped = false
                started = true
                continue
            }
            if character == "\\" && quote != "'" {
                escaped = true
                started = true
                continue
            }
            if let activeQuote = quote {
                started = true
                if character == activeQuote { quote = nil; continue }
                current.append(character)
                continue
            }
            if character == "'" || character == "\"" {
                quote = character
                started = true
                continue
            }
            if character.isWhitespace {
                if started { arguments.append(current); current = ""; started = false }
                continue
            }
            current.append(character)
            started = true
        }
        if escaped { throw CommandLineError.unfinishedEscape }
        if quote != nil { throw CommandLineError.unfinishedQuote }
        if started { arguments.append(current) }
        return arguments
    }
}
