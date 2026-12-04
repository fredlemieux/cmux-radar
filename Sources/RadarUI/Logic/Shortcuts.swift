/// Whether the keyboard may do what `routed` asks. ⌘1–9 may only send chips with shortcuts:
/// chips inferred from a list under a closing question are click only, because a shortcut fires
/// without the label being read. Jump is always fine.
///
/// Kept apart from `KeyCommands.swift`, and free of the operators Muter mutates: Muter 17 can't
/// compile mutants in nonisolated functions of this main-actor module (the nightly run fails the
/// same way on `Formatting.swift`).
nonisolated func keyboardMayPerform(_ routed: RoutedKey, in sessions: [SessionCardModel]) -> Bool {
    guard case let .pick(sessionID, _) = routed else {
        return true
    }
    return session(sessionID, in: sessions)?.repliesHaveShortcuts ?? false
}
