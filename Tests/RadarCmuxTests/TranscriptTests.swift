// MUTATION-VERIFIED: killed 13/13 mutants on 2026-12-02 (Transcript.swift)
import RadarCmux
import Testing

// Claude Code transcript lines, built to the shape cmux 0.64.22 reads them in
// (`readTranscriptSummary` and `extractMessageText`, CLI/cmux.swift): one JSON object per line, a
// `type`, and a `message` whose `content` is a string or a list of typed blocks. Text is made up.

private func assistant(_ blocks: [[String: Any?]], id: String? = "msg_1", sidechain: Bool = false) -> String {
    json(["type": "assistant", "isSidechain": sidechain, "message": ["id": id, "role": "assistant", "content": blocks] as [String: Any?]])
}

private func user(_ content: Any, meta: Bool = false) -> String {
    json(["type": "user", "isMeta": meta, "message": ["role": "user", "content": content]])
}

/// What Claude Code writes after `/compact` or auto-compaction: a user line, not marked meta.
private func compactionSummary(flag: String) -> String {
    json(["type": "user", flag: true, "message": ["role": "user", "content": "This session is being continued."]])
}

private func said(_ text: String) -> [String: Any?] {
    ["type": "text", "text": text]
}

private func toolCall() -> [String: Any?] {
    ["type": "tool_use", "id": "toolu_1", "name": "Bash", "input": ["command": "ls"]]
}

private func thought() -> [String: Any?] {
    ["type": "thinking", "thinking": "Considering the options."]
}

private func toolOutput() -> [String: Any?] {
    ["type": "tool_result", "tool_use_id": "toolu_1", "content": "a.txt"]
}

private func read(_ lines: String...) -> TranscriptText {
    transcriptText(lines.joined(separator: "\n"))
}

enum TranscriptTests {
    struct TheLastAgentMessage {
        @Test func `is the text of the final assistant message`() {
            let text = read(assistant([said("First.")], id: "msg_1"), assistant([said("Second.")], id: "msg_2"))
            #expect(text.lastAgentMessage == "Second.")
        }

        @Test func `joins the text blocks of one message written over several lines`() {
            let text = read(assistant([said("Done.")], id: "msg_1"), assistant([said("1. Ship\n2. Wait")], id: "msg_1"))
            #expect(text.lastAgentMessage == "Done.\n\n1. Ship\n2. Wait")
        }

        @Test func `joins the text blocks of one line`() {
            #expect(read(assistant([said("Done."), said("Next?")])).lastAgentMessage == "Done.\n\nNext?")
        }

        @Test func `doesn't join lines that carry no message id`() {
            let text = read(assistant([said("First.")], id: nil), assistant([said("Second.")], id: nil))
            #expect(text.lastAgentMessage == "Second.")
        }

        @Test func `skips tool calls`() {
            #expect(read(assistant([said("Running it."), toolCall()])).lastAgentMessage == "Running it.")
        }

        @Test func `skips thinking`() {
            #expect(read(assistant([thought(), said("Done.")])).lastAgentMessage == "Done.")
        }

        @Test func `keeps the last text when the latest message only calls a tool`() {
            let text = read(assistant([said("Checking.")], id: "msg_1"), assistant([toolCall()], id: "msg_2"))
            #expect(text.lastAgentMessage == "Checking.")
        }

        @Test func `trims the whitespace around it`() {
            #expect(read(assistant([said("\n  Done.  \n")])).lastAgentMessage == "Done.")
        }

        @Test func `skips a subagent's messages`() {
            let text = read(assistant([said("Main.")], id: "msg_1"), assistant([said("Subagent.")], id: "msg_2", sidechain: true))
            #expect(text.lastAgentMessage == "Main.")
        }

        @Test func `reads a message written as a plain string`() {
            let line = json(["type": "assistant", "message": ["id": "msg_1", "role": "assistant", "content": "Done."]])
            #expect(read(line).lastAgentMessage == "Done.")
        }

        @Test func `is nil without assistant text`() {
            #expect(read(assistant([toolCall()])).lastAgentMessage == nil)
        }
    }

    struct TheLastUserMessage {
        @Test func `skips a compaction summary`() {
            #expect(read(user("Ship it."), compactionSummary(flag: "isCompactSummary")).lastUserMessage == "Ship it.")
        }

        @Test func `skips a line shown only in the transcript view`() {
            #expect(read(user("Ship it."), compactionSummary(flag: "isVisibleInTranscriptOnly")).lastUserMessage == "Ship it.")
        }

        @Test func `is the last prompt the user sent`() {
            #expect(read(user("Add tests."), user("Now ship it.")).lastUserMessage == "Now ship it.")
        }

        @Test func `reads a prompt sent as text blocks`() {
            #expect(read(user([said("Ship it.")])).lastUserMessage == "Ship it.")
        }

        @Test func `skips tool results`() {
            #expect(read(user("Ship it."), user([toolOutput()])).lastUserMessage == "Ship it.")
        }

        @Test func `skips entries Claude Code marks as meta`() {
            #expect(read(user("Ship it."), user("Caveat: generated.", meta: true)).lastUserMessage == "Ship it.")
        }

        @Test func `skips command and system wrappers`() {
            #expect(read(user("Ship it."), user("<command-name>/clear</command-name>")).lastUserMessage == "Ship it.")
        }

        @Test func `skips the marker left by an interrupted turn`() {
            #expect(read(user("Ship it."), user([said("[Request interrupted by user]")])).lastUserMessage == "Ship it.")
        }

        @Test func `is nil without a prompt`() {
            #expect(read(assistant([said("Hello.")])).lastUserMessage == nil)
        }
    }

    struct ATail {
        @Test func `reads a message holding a Unicode line separator`() {
            let line = #"{"type":"assistant","message":{"id":"msg_1","content":[{"type":"text","text":"One\#u{2028}two"}]}}"#
            #expect(read(line).lastAgentMessage == "One\u{2028}two")
        }

        @Test func `skips the line the tail read cut through`() {
            let cut = String(assistant([said("Older.")], id: "msg_1").dropFirst(9))
            #expect(read(cut, user("Ship it.")).lastAgentMessage == nil)
        }

        @Test func `skips lines that aren't JSON`() {
            #expect(read(assistant([said("Done.")]), "not json").lastAgentMessage == "Done.")
        }

        @Test func `skips records that aren't messages`() {
            let record = json(["type": "system", "message": ["role": "assistant", "content": [said("Status.")]]])
            #expect(read(assistant([said("Done.")]), record).lastAgentMessage == "Done.")
        }
    }

    struct WideningTheRead {
        @Test func `is needed without an agent message`() {
            #expect(needsWiderRead(TranscriptText(lastUserMessage: "Ship it.", lastAgentMessage: nil)))
        }

        @Test func `is needed without a user message`() {
            #expect(needsWiderRead(TranscriptText(lastUserMessage: nil, lastAgentMessage: "Done.")))
        }

        @Test func `isn't needed with both`() {
            #expect(!needsWiderRead(TranscriptText(lastUserMessage: "Ship it.", lastAgentMessage: "Done.")))
        }
    }
}
