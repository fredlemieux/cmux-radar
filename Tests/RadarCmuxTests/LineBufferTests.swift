// MUTATION-VERIFIED: killed 1/1 mutants on 2026-12-01 (LineBuffer.swift)
import Foundation
import RadarCmux
import Testing

private func bytes(_ text: String) -> Data {
    Data(text.utf8)
}

enum LineBufferTests {
    struct Splitting {
        @Test func `returns a complete line`() {
            var buffer = LineBuffer()
            #expect(buffer.append(bytes("{\"a\":1}\n")) == ["{\"a\":1}"])
        }

        @Test func `returns every line in one chunk`() {
            var buffer = LineBuffer()
            #expect(buffer.append(bytes("one\ntwo\n")) == ["one", "two"])
        }

        @Test func `holds a partial line back`() {
            var buffer = LineBuffer()
            #expect(buffer.append(bytes("par")).isEmpty)
        }

        @Test func `completes a line split across chunks`() {
            var buffer = LineBuffer()
            _ = buffer.append(bytes("par"))
            #expect(buffer.append(bytes("tial\nnext")) == ["partial"])
        }

        @Test func `drops blank lines`() {
            var buffer = LineBuffer()
            #expect(buffer.append(bytes("\n\none\n")) == ["one"])
        }

        @Test func `drops a line that isn't UTF-8`() {
            var buffer = LineBuffer()
            #expect(buffer.append(Data([0xFF, 0xFE, 0x0A])).isEmpty)
        }
    }
}
