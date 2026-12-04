public import RadarUI

/// Realistic, person-agnostic sample sessions for stories, playgrounds and snapshots.
public nonisolated enum SampleSessions {
    public static let waiting = SessionCardModel(
        id: "api-gateway",
        name: "api-gateway",
        location: "~/code/api-gateway",
        age: "3m",
        status: .waiting,
        summary: "Added rate limiting to the public routes. Load test passes at 2k rps; p99 went from 41 ms to 44 ms.",
        question: "Ship it behind a feature flag, enable it for everyone, or add per-tenant limits first?",
        replies: [
            ReplyOption(index: 1, label: "Feature flag"),
            ReplyOption(index: 2, label: "Everyone"),
            ReplyOption(index: 3, label: "Per-tenant first"),
        ],
    )

    public static let waitingNoReplies = SessionCardModel(
        id: "docs-site",
        name: "docs-site",
        location: "~/code/docs",
        age: "12m",
        status: .waiting,
        summary: "Rewrote the getting-started guide and fixed 14 broken links.",
        question: "Anything you want changed before I open the pull request?",
    )

    public static let waitingCantReply = SessionCardModel(
        id: "remote-box",
        name: "remote-box",
        location: "ssh: build-01",
        age: "6m",
        status: .waiting,
        summary: "Finished the dependency upgrade on the build host.",
        question: "Restart the build agents now?",
        canReply: false,
    )

    public static let permission = SessionCardModel(
        id: "billing-migration",
        name: "billing-migration",
        location: "~/code/billing",
        age: "1m",
        status: .permission,
        summary: "Ready to backfill invoice totals on staging.",
        permission: PermissionModel(command: "$ pnpm db:migrate --env staging", expiresIn: "1:48 left"),
    )

    /// A permission that has only just appeared: its buttons are inert for a moment.
    public static let permissionJustArrived = SessionCardModel(
        id: "billing-migration",
        name: "billing-migration",
        location: "~/code/billing",
        age: "now",
        status: .permission,
        summary: "Ready to backfill invoice totals on staging.",
        permission: PermissionModel(command: "$ pnpm db:migrate --env staging", expiresIn: "1:55 left"),
        armed: false,
    )

    public static let permissionExpired = SessionCardModel(
        id: "infra",
        name: "infra",
        location: "~/code/infra",
        age: "4m",
        status: .permission,
        permission: PermissionModel(command: "$ terraform apply -target=module.cache", expired: true),
    )

    public static let working = SessionCardModel(
        id: "mobile-app",
        name: "mobile-app",
        location: "~/code/mobile",
        age: "1:12",
        status: .working,
        summary: "Running the test suite: 42 of 58 passing so far.",
        progress: 0.72,
    )

    /// A working session whose last reply was preamble first, result last: the summary is its
    /// last paragraph, the detail the whole reply.
    public static let afterLongReply = SessionCardModel(
        id: "http-client",
        name: "http-client",
        location: "~/code/http-client",
        age: "2m",
        status: .working,
        summary: "Tests pass locally, and the flaky integration test is green ten runs in a row.",
        detail: [DetailBlock("""
        You're right that the retry loop was the problem. I went back through the client and the backoff \
        never reset after a success, so every later failure waited the maximum delay.

        I changed three things:
        - the backoff resets after any 2xx
        - the jitter is applied once, not per attempt
        - the cap is now read from config

        The integration suite had been hiding this: its fake server always answered on the second \
        attempt, so the backoff never reached the cap. It now fails the first three attempts.

        Tests pass locally, and the flaky integration test is green ten runs in a row.
        """)],
        progress: 0.35,
    )

    /// A reply split into decorated stages, as the card shows it once rules and markers are gone.
    public static let afterDecoratedReply = SessionCardModel(
        id: "cache-layer",
        name: "cache-layer",
        location: "~/code/cache",
        age: "5m",
        status: .working,
        summary: "Result: the stale entries came from a missing ttl on the warm path. Fixed and covered by a test.",
        detail: [DetailBlock("""
        Looking at how the cache is invalidated before changing anything.

        Result: the stale entries came from a missing ttl on the warm path. Fixed and covered by a test.
        """)],
        progress: 0.8,
    )

    /// Options with a closing question under them: the question is the summary, the options chips.
    public static let optionsUnderClosingLine = SessionCardModel(
        id: "orders-migration",
        name: "orders-migration",
        location: "~/code/orders",
        age: "1m",
        status: .waiting,
        summary: "Which do you prefer?",
        detail: [DetailBlock("""
        The migration is ready. Two ways to roll it out:

        1. Behind a feature flag
        2. For everyone at once

        Which do you prefer?
        """)],
        replies: [
            ReplyOption(index: 1, label: "Behind a feature flag"),
            ReplyOption(index: 2, label: "For everyone at once"),
        ],
    )

    /// A command to approve under the ask: expanded, the code shows in monospace.
    public static let commandToApprove = SessionCardModel(
        id: "release",
        name: "release",
        location: "~/code/release",
        age: "1m",
        status: .working,
        summary: "Run the deploy now?",
        detail: [
            DetailBlock("The build is green and the changelog is updated.\n\nRun the deploy now?"),
            DetailBlock("make deploy ENV=staging\nmake smoke-test ENV=staging", isCode: true),
        ],
        progress: 0.9,
    )

    public static let idle = SessionCardModel(
        id: "data-pipeline",
        name: "data-pipeline",
        age: "2h",
        status: .idle,
        summary: "Updated the nightly export schedule",
    )

    public static let idleOld = SessionCardModel(
        id: "design-tokens",
        name: "design-tokens",
        age: "3d",
        status: .idle,
        summary: "Idle since Monday",
    )

    /// A typical mixed day. Within each status the order is oldest first, as the app passes it;
    /// the list sorts by urgency and keeps that order inside each group.
    public static let typical: [SessionCardModel] = [working, idleOld, waiting, permission, idle]

    /// Twelve sessions, to check scrolling and density.
    public static let many: [SessionCardModel] = typical + (1 ... 7).map { number in
        SessionCardModel(
            id: "service-\(number)",
            name: "service-\(number)",
            age: "\(60 - number * 8)m",
            status: .idle,
            summary: "Nothing new",
        )
    }

    public static let allWaiting: [SessionCardModel] = [waiting, waitingNoReplies, permission]
}
