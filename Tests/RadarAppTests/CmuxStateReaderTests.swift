// MUTATION-VERIFIED: n/a: RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
import Foundation
@testable import RadarApp
import Testing

/// A file holding `text`, in a fresh temporary directory, removed when the suite is done.
private final class TempFile {
    let path: String
    private let directory: URL

    init(_ text: String) throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        path = directory.appendingPathComponent("transcript.jsonl").path
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}

enum CmuxStateReaderTests {
    struct ReadingATail {
        @Test func `reads only the end of a file`() throws {
            let file = try TempFile("one\ntwo\nthree\n")
            #expect(readTail(file.path, bytes: 8)?.text.contains("one") == false)
        }

        @Test func `drops the line the read cut through`() throws {
            let file = try TempFile("one\ntwo\nthree\n")
            #expect(readTail(file.path, bytes: 8)?.text == "\nthree\n")
        }

        @Test func `drops a character the read cut in half`() throws {
            let file = try TempFile("\u{E9}\nok\n")
            #expect(readTail(file.path, bytes: 5)?.text == "\nok\n")
        }

        @Test func `says when the read stopped short of the start`() throws {
            let file = try TempFile("one\ntwo\nthree\n")
            #expect(readTail(file.path, bytes: 8)?.wholeFile == false)
        }

        @Test func `reads a file smaller than the tail whole`() throws {
            let file = try TempFile("one\n")
            #expect(readTail(file.path, bytes: 10) == FileTail(text: "one\n", wholeFile: true))
        }

        @Test func `is nil for a missing file`() {
            #expect(readTail("/nonexistent/transcript.jsonl", bytes: 10) == nil)
        }
    }
}
