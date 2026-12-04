internal import AppKit
internal import Foundation
internal import RadarCmux
internal import RadarUI
internal import SwiftUI

/// The menu bar app: the Classic popover bound to live cmux sessions. `make run`.
@main
struct RadarApp: App {
    @NSApplicationDelegateAdaptor(RadarAppDelegate.self) private var delegate
    @State private var store: RadarStore

    /// Connects at launch, not when the popover first opens (its content only exists while open).
    init() {
        let store = RadarStore(
            client: CmuxClient(socketPaths: discoverSocketPaths),
            home: NSHomeDirectory(),
            summaryLine: summaryLineFromDefaults(),
            activateCmux: openCmux,
        )
        store.start()
        _store = State(initialValue: store)
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverContent(store: store)
                .radarTheme(.classic)
        } label: {
            MenuBarLabel(summary: StatusSummary(store.cards), connection: store.connection)
        }
        .menuBarExtraStyle(.window)
    }
}

/// No Dock icon and no main window: Radar lives in the menu bar only.
final class RadarAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

/// The sockets to try, read afresh for every connection so a moved or restarted cmux is found
/// without restarting Radar (`socketCandidates`).
nonisolated func discoverSocketPaths() -> [String] {
    let home = NSHomeDirectory()
    var contents: [String?] = []
    for marker in socketMarkerPaths(home: home) {
        contents.append(try? String(contentsOfFile: marker, encoding: .utf8))
    }
    return socketCandidates(environment: ProcessInfo.processInfo.environment, markerContents: contents, home: home, userID: getuid())
}

/// The menu bar item. Menu bar labels are drawn as a template image, so this is a glyph plus the
/// number of sessions that need the user, or a warning glyph while cmux can't be reached.
struct MenuBarLabel: View {
    let summary: StatusSummary
    let connection: CmuxConnection

    var body: some View {
        if connection == .connected || connection == .connecting {
            Image(systemName: "dot.radiowaves.left.and.right")
                .accessibilityLabel("cmux radar")
            if summary.needingYou > 0 {
                Text(String(summary.needingYou))
            }
        } else {
            Image(systemName: "exclamationmark.triangle")
                .accessibilityLabel("cmux radar can't reach cmux")
        }
    }
}

/// The popover's body: the Classic popover, or what to do while cmux can't be reached, plus a
/// notice line and Quit (an accessory app has no menu to quit from).
struct PopoverContent: View {
    let store: RadarStore

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 8) {
            if let message = connectionMessage(store.connection) {
                ConnectionNotice(message: message)
            } else {
                ClassicPopover(sessions: store.cards, drafts: $store.drafts, actions: store.actions, onOpenCmux: openCmux)
                    .frame(height: popoverHeight)
            }
            HStack {
                if let notice = store.notice {
                    Text(notice).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(.link)
                    .font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }
}

/// The session list scrolls, so it has no natural height and a menu bar window would shrink it to
/// one card. A fixed height that fits under the menu bar on a 13-inch laptop.
let popoverHeight: CGFloat = 640

func openCmux() {
    NSRunningApplication.runningApplications(withBundleIdentifier: "com.cmuxterm.app").first?.activate()
}
