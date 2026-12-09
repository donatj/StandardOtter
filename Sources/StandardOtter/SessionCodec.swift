import Foundation

enum SessionCodec {
    static func decode(_ data: Data) -> [SavedWindow]? {
        try? JSONDecoder().decode([SavedWindow].self, from: data)
    }

    static func encode(_ windows: [SavedWindow]) throws -> Data {
        try JSONEncoder().encode(windows)
    }
}
