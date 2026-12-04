public import RadarCore

// Whether Radar may type into a session's tab: the agent cmux recorded must be the process running
// now, in that tab, in the foreground of its terminal. Otherwise the tab may be at a shell prompt,
// which would run the text as a command. The kernel facts come from `proc_pidinfo` in RadarApp;
// everything here is pure.

/// A process by pid and start time, as cmux records it (`AgentPIDProcessIdentity`,
/// Sources/AgentPIDProcessIdentity.swift in cmux 0.64.22). Two processes that share a pid never
/// share a start time.
public struct AgentProcess: Equatable, Sendable {
    public let pid: Int32
    public let startSeconds: Int64
    public let startMicroseconds: Int64

    public init(pid: Int32, startSeconds: Int64, startMicroseconds: Int64) {
        self.pid = pid
        self.startSeconds = startSeconds
        self.startMicroseconds = startMicroseconds
    }
}

/// What cmux's hook state file says about a session's agent: its process and the tab it last ran in.
public struct AgentRecord: Equatable, Sendable {
    public let process: AgentProcess
    public let surfaceID: String?

    public init(process: AgentProcess, surfaceID: String?) {
        self.process = process
        self.surfaceID = surfaceID
    }
}

/// The record cmux keeps for a Claude session, or nil when the file doesn't list it or the record is
/// incomplete or out of range. Checked the way cmux checks it before restoring a session
/// (Sources/RestorableAgentSession.swift:1179-1195 in cmux 0.64.22).
public func agentRecord(of id: SessionID, fromHookSessions text: String) -> AgentRecord? {
    let prefix = "claude-"
    guard id.rawValue.hasPrefix(prefix),
          let record = decodeLine(WireHookSessions.self, from: text)?.sessions?[String(id.rawValue.dropFirst(prefix.count))],
          let pid = record.pid, pid > 0, pid <= Int(Int32.max),
          let seconds = record.pidStartSeconds, seconds >= 0,
          let microseconds = record.pidStartMicroseconds, microseconds >= 0, microseconds < 1_000_000
    else {
        return nil
    }
    let process = AgentProcess(pid: Int32(pid), startSeconds: seconds, startMicroseconds: microseconds)
    return AgentRecord(process: process, surfaceID: record.surfaceId)
}

/// A process as the kernel reports it now (`proc_bsdinfo`, sys/proc_info.h).
public struct LiveProcess: Equatable, Sendable {
    public let identity: AgentProcess
    /// `pbi_status`: `SRUN`, `SSLEEP`, `SSTOP`, `SZOMB`… (sys/proc.h).
    public let status: UInt32
    /// `pbi_pgid`: the process's group.
    public let group: UInt32
    /// `e_tdev`: its controlling terminal, `NODEV` (all ones) when it has none.
    public let terminal: UInt32
    /// `e_tpgid`: the group in the foreground of that terminal, 0 when there is none.
    public let terminalForegroundGroup: UInt32

    public init(identity: AgentProcess, status: UInt32, group: UInt32, terminal: UInt32, terminalForegroundGroup: UInt32) {
        self.identity = identity
        self.status = status
        self.group = group
        self.terminal = terminal
        self.terminalForegroundGroup = terminalForegroundGroup
    }
}

/// sys/proc.h.
public let processStopped: UInt32 = 4
public let processZombie: UInt32 = 5
/// `NODEV` as `e_tdev` holds it.
public let noTerminal = UInt32.max

/// What the check before typing found. Only `.running` lets Radar type.
public enum AgentCheck: Equatable, Sendable {
    case running
    /// No usable record: not a Claude session, cmux recorded no start time, or the file is unreadable.
    case unconfirmed
    /// The record says the agent now runs in another tab (`claude --resume` elsewhere).
    case otherTab
    /// No process has the recorded pid, or it is a zombie.
    case exited
    /// Another process has the recorded pid.
    case pidReused
    /// Stopped (Ctrl-Z): the shell has the terminal.
    case suspended
    /// Running, but its group isn't in the foreground of its terminal, or it has no terminal.
    case notInForeground
}

/// Decides from the record and the live process whether typing into `surfaceID` reaches the agent.
/// Anything unknown refuses.
public func checkAgent(_ record: AgentRecord?, typingInto surfaceID: String, live: LiveProcess?) -> AgentCheck {
    guard let record, let recordedSurface = record.surfaceID else {
        return .unconfirmed
    }
    guard isSameSurface(recordedSurface, surfaceID) else {
        return .otherTab
    }
    guard let live, live.status != processZombie else {
        return .exited
    }
    guard live.identity == record.process else {
        return .pidReused
    }
    guard live.status != processStopped else {
        return .suspended
    }
    return ownsItsTerminal(live) ? .running : .notInForeground
}

/// The process's group is the foreground group of the terminal it controls.
func ownsItsTerminal(_ process: LiveProcess) -> Bool {
    let hasTerminal = process.terminal != noTerminal && process.terminalForegroundGroup != 0
    return hasTerminal && process.group == process.terminalForegroundGroup
}

func isSameSurface(_ lhs: String, _ rhs: String) -> Bool {
    lhs.uppercased() == rhs.uppercased()
}
