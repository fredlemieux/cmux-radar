// MUTATION-VERIFIED: n/a: RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
import Darwin
import Foundation
@testable import RadarApp
import RadarCmux
import RadarCore
import Testing

// The real kernel reads behind the check before typing, with no fakes: each test starts its own
// short-lived child process (`sleep`, under `script` for a terminal of its own, or after `setsid`
// for none) and kills it at the end. Nothing here talks to cmux or activates an app.

private let claudeUUID = "11111111-2222-3333-4444-555555555555"
private let session = SessionID("claude-\(claudeUUID)")

/// A child process, killed and reaped when the test ends.
private final class Child: Sendable {
    let process: Process

    init(_ path: String, _ arguments: [String]) throws {
        process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    var pid: Int32 {
        process.processIdentifier
    }

    func end() {
        kill(pid, SIGKILL)
        process.waitUntilExit()
    }
}

/// Waits up to five seconds for `condition`; true once it holds.
private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0 ..< 250 {
        if condition() {
            return true
        }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

/// The first child of `pid`, from the kernel's process list.
private func firstChild(of pid: Int32) -> Int32? {
    var pids = [pid_t](repeating: 0, count: 64)
    let bytes = proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(pid), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    let count = Int(bytes) / MemoryLayout<pid_t>.size
    return pids.prefix(count).first { $0 > 0 }
}

/// `sleep` in the foreground of a pseudo-terminal of its own, as an agent runs in its tab. Returns
/// the `script` parent (to end) and the `sleep` pid.
private func sleepInATerminal() async throws -> (Child, Int32) {
    let script = try Child("/usr/bin/script", ["-q", "/dev/null", "/bin/sleep", "30"])
    var sleeper: Int32?
    _ = await eventually {
        sleeper = firstChild(of: script.pid)
        return sleeper.flatMap(runningProcess(pid:)).map { $0.group == $0.terminalForegroundGroup && $0.group != 0 } ?? false
    }
    return try (script, #require(sleeper))
}

/// This process's start time as `sysctl` reports it, a second, independent reading.
private func sysctlStart(of pid: Int32) -> (Int64, Int64)? {
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    var info = kinfo_proc()
    var length = MemoryLayout<kinfo_proc>.stride
    guard sysctl(&mib, u_int(mib.count), &info, &length, nil, 0) == 0 else {
        return nil
    }
    let start = info.kp_proc.p_un.__p_starttime
    return (Int64(start.tv_sec), Int64(start.tv_usec))
}

/// A temporary home whose `claude-hook-sessions.json` records `process` in surface `S1`.
private func home(recording process: AgentProcess, microsecondsOff: Int64 = 0) throws -> URL {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: home.appendingPathComponent(".cmuxterm"), withIntermediateDirectories: true)
    let record = #"{"sessionId":"\#(claudeUUID)","surfaceId":"S1","pid":\#(process.pid),"#
        + #""pidStartSeconds":\#(process.startSeconds),"pidStartMicroseconds":\#(process.startMicroseconds + microsecondsOff)}"#
    let file = #"{"version":1,"sessions":{"\#(claudeUUID)":\#(record)}}"#
    try Data(file.utf8).write(to: URL(fileURLWithPath: hookSessionsPath(home: home.path)))
    return home
}

private func check(_ home: URL, typingInto surface: String = "S1") async -> AgentCheck {
    defer { try? FileManager.default.removeItem(at: home) }
    return await DiskStateReader(home: home.path).agentCheck(session, typingInto: surface)
}

@Suite(.timeLimit(.minutes(1)))
enum AgentProcessTests {
    struct ReadingAProcess {
        @Test func `reads this process`() {
            #expect(runningProcess(pid: getpid())?.identity.pid == getpid())
        }

        @Test func `reads the start time sysctl reports`() throws {
            let identity = try #require(runningProcess(pid: getpid())?.identity)
            #expect(sysctlStart(of: getpid()).map { $0 == (identity.startSeconds, identity.startMicroseconds) } == true)
        }

        @Test func `reads nothing for pid zero`() {
            #expect(runningProcess(pid: 0) == nil)
        }

        @Test func `reads nothing for a child that exited and was reaped`() throws {
            let child = try Child("/usr/bin/true", [])
            child.process.waitUntilExit()
            #expect(runningProcess(pid: child.pid) == nil)
        }

        @Test func `reads a stopped process as stopped`() async throws {
            let child = try Child("/bin/sleep", ["30"])
            defer { child.end() }
            kill(child.pid, SIGSTOP)
            #expect(await eventually { runningProcess(pid: child.pid)?.status == processStopped })
        }

        @Test func `reads a process with no terminal as having none`() async throws {
            let child = try Child("/usr/bin/perl", ["-MPOSIX", "-e", "setsid(); sleep 30"])
            defer { child.end() }
            _ = await eventually { runningProcess(pid: child.pid)?.group == UInt32(child.pid) }
            #expect(runningProcess(pid: child.pid)?.terminal == noTerminal)
        }

        @Test func `reads the foreground process of a terminal as owning it`() async throws {
            let (script, sleeper) = try await sleepInATerminal()
            defer { script.end() }
            let process = try #require(runningProcess(pid: sleeper))
            #expect(process.group == process.terminalForegroundGroup)
        }
    }

    struct CheckingAnAgentOnDisk {
        @Test func `lets Radar type into the agent the file records`() async throws {
            let (script, sleeper) = try await sleepInATerminal()
            defer { script.end() }
            let agent = try #require(runningProcess(pid: sleeper)?.identity)
            #expect(try await check(home(recording: agent)) == .running)
        }

        @Test func `refuses a start time one microsecond off`() async throws {
            let (script, sleeper) = try await sleepInATerminal()
            defer { script.end() }
            let agent = try #require(runningProcess(pid: sleeper)?.identity)
            #expect(try await check(home(recording: agent, microsecondsOff: 1)) == .pidReused)
        }

        @Test func `refuses a tab the agent no longer runs in`() async throws {
            let (script, sleeper) = try await sleepInATerminal()
            defer { script.end() }
            let agent = try #require(runningProcess(pid: sleeper)?.identity)
            #expect(try await check(home(recording: agent), typingInto: "S2") == .otherTab)
        }

        @Test func `refuses an agent that has exited`() async throws {
            let (script, sleeper) = try await sleepInATerminal()
            let agent = try #require(runningProcess(pid: sleeper)?.identity)
            kill(sleeper, SIGKILL)
            script.end()
            _ = await eventually { runningProcess(pid: sleeper) == nil }
            #expect(try await check(home(recording: agent)) == .exited)
        }

        @Test func `refuses a suspended agent`() async throws {
            let (script, sleeper) = try await sleepInATerminal()
            defer { script.end() }
            let agent = try #require(runningProcess(pid: sleeper)?.identity)
            kill(sleeper, SIGSTOP)
            _ = await eventually { runningProcess(pid: sleeper)?.status == processStopped }
            #expect(try await check(home(recording: agent)) == .suspended)
        }

        @Test func `refuses an agent that isn't in its terminal's foreground`() async throws {
            let child = try Child("/usr/bin/perl", ["-MPOSIX", "-e", "setsid(); sleep 30"])
            defer { child.end() }
            _ = await eventually { runningProcess(pid: child.pid)?.group == UInt32(child.pid) }
            let agent = try #require(runningProcess(pid: child.pid)?.identity)
            #expect(try await check(home(recording: agent)) == .notInForeground)
        }

        @Test func `can't confirm an agent without the state file`() async {
            let empty = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            #expect(await check(empty) == .unconfirmed)
        }
    }
}
