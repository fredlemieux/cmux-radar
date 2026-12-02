// MUTATION-VERIFIED: n/a: RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
import Foundation
@testable import RadarApp
import RadarCmux
import RadarCore
import Testing

/// Runs `body` with a fresh temporary directory, then removes it.
private func inTemporaryDirectory<T>(_ body: (URL) async throws -> T) async throws -> T {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    return try await body(directory)
}

/// Writes `bytes` to `name` under `directory` and returns its path.
private func write(_ bytes: [UInt8], to name: String, in directory: URL) throws -> String {
    let url = directory.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(bytes).write(to: url)
    return url.path
}

/// The tail of a file holding `bytes`.
private func tail(of bytes: [UInt8], bytes count: Int) async throws -> FileTail? {
    try await inTemporaryDirectory { try readTail(write(bytes, to: "t.jsonl", in: $0), bytes: count) }
}

private func tail(of text: String, bytes count: Int) async throws -> FileTail? {
    try await tail(of: Array(text.utf8), bytes: count)
}

private let prompt = #"{"type":"user","message":{"role":"user","content":"Fix the login bug."}}"#
private let reply = #"{"type":"assistant","message":{"id":"msg_1","content":[{"type":"text","text":"Fixed."}]}}"#

enum CmuxStateReaderTests {
    struct ReadingATail {
        @Test func `reads only the end of a file`() async throws {
            #expect(try await tail(of: "one\ntwo\nthree\n", bytes: 8)?.text.contains("one") == false)
        }

        @Test func `drops the line the read cut through`() async throws {
            #expect(try await tail(of: "one\ntwo\nthree\n", bytes: 8)?.text == "three\n")
        }

        @Test func `drops a character the read cut in half at the start`() async throws {
            #expect(try await tail(of: "\u{E9}\nok\n", bytes: 5)?.text == "ok\n")
        }

        @Test func `keeps the complete lines when the file ends mid-character`() async throws {
            #expect(try await tail(of: Array("one\ntwo\n".utf8) + [0xC3], bytes: 100)?.text == "one\ntwo")
        }

        @Test func `reads no lines, not nothing, when one line fills the window`() async throws {
            #expect(try await tail(of: "aaaaaaaaaa\n", bytes: 5)?.text.isEmpty == true)
        }

        @Test func `says when the read stopped short of the start`() async throws {
            #expect(try await tail(of: "one\ntwo\nthree\n", bytes: 8)?.wholeFile == false)
        }

        @Test func `reads a file smaller than the tail whole`() async throws {
            #expect(try await tail(of: "one\n", bytes: 10) == FileTail(text: "one\n", wholeFile: true))
        }

        @Test func `is nil for a missing file`() {
            #expect(readTail("/nonexistent/transcript.jsonl", bytes: 10) == nil)
        }
    }

    struct ReadingATranscript {
        @Test func `reads further back when the first tail holds no reply`() async throws {
            let text = try await inTemporaryDirectory { directory in
                let path = try write(Array((reply + "\n" + prompt + "\n").utf8), to: "t.jsonl", in: directory)
                return readTranscript(path, firstBytes: prompt.utf8.count + 2, maxBytes: 4096)
            }
            #expect(text?.lastAgentMessage == "Fixed.")
        }

        @Test func `is nil for a missing transcript`() {
            #expect(readTranscript("/nonexistent/transcript.jsonl") == nil)
        }
    }

    struct ReadingTheStateFile {
        @Test func `maps sessions to transcripts from the file under home`() async throws {
            let state = #"{"sessions":{"abc":{"transcriptPath":"/tmp/t/a.jsonl"}}}"#
            let paths = try await inTemporaryDirectory { home in
                _ = try write(Array(state.utf8), to: ".cmuxterm/claude-hook-sessions.json", in: home)
                return await DiskStateReader(home: home.path).transcriptPaths()
            }
            #expect(paths == [SessionID("claude-abc"): "/tmp/t/a.jsonl"])
        }

        @Test func `is nil without the file`() async throws {
            let paths = try await inTemporaryDirectory { await DiskStateReader(home: $0.path).transcriptPaths() }
            #expect(paths == nil)
        }
    }
}
