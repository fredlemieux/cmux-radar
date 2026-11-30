public import Foundation

/// Splits bytes read from the socket into newline-delimited lines (cmux writes one JSON object
/// per line). Bytes after the last newline wait for the next read.
public struct LineBuffer: Sendable {
    private var pending = Data()

    public init() {}

    /// Appends `chunk` and returns every line it completed, without the newline. Blank lines and
    /// lines that aren't UTF-8 are dropped.
    public mutating func append(_ chunk: Data) -> [String] {
        pending.append(chunk)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            let line = String(bytes: pending[pending.startIndex ..< newline], encoding: .utf8)
            pending.removeSubrange(pending.startIndex ... newline)
            if let line = nonEmpty(line) {
                lines.append(line)
            }
        }
        return lines
    }
}
