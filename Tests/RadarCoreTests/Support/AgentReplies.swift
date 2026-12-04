// MUTATION-VERIFIED: n/a — shared fixtures
// Synthetic agent replies, written for these tests: the shapes real replies take (preamble first,
// the ask last, decorated section markers), with no real names, paths or content.

/// Preamble up top, the result and the ask in the last paragraph.
let preambleHeavyReply = """
You're right that the retry loop was the problem. I went back through the client and the \
backoff never reset after a success, so every later failure waited the maximum delay.

I changed three things:
- the backoff resets after any 2xx
- the jitter is applied once, not per attempt
- the cap is now read from config

Tests pass locally. Want me to open the pull request?
"""

/// A reply split into decorated sections, closing on a bare rule.
let decorationHeavyReply = """
━━━ Investigation ━━━

Looking at how the cache is invalidated before changing anything.

=== Step 2 of 5 ===

**Result:** the stale entries came from a missing `ttl` on the warm path. Fixed and covered by a test.

━━━━━━━━━━━━━━━━━━━━
"""

/// Options, then a closing question under them.
let optionsWithClosingLine = """
The migration is ready. Two ways to roll it out:

1. Behind a feature flag
2. For everyone at once

Which do you prefer?
"""

/// The question asked, then a sign-off under it.
let questionThenSignOff = """
Moved the parser into its own module and updated the imports.

Want me to open the pull request?

Let me know if anything is unclear.
"""

/// A question that frames the options, then the options.
let questionAboveOptions = """
Which storage should the cache use?

1. Redis
2. In memory
"""

/// A report of what was done as a numbered list, then a yes/no question.
let stepsThenYesNoQuestion = """
I changed two things:
1. Renamed the handler
2. Moved validation to the boundary

Shall I commit?
"""

/// A numbered list that is program output, inside a code block, then a closing question.
let listInsideCodeBlock = """
Order the suite ran in:
```
1. test_login
2. test_logout
```
Should I reorder them?
"""

/// A command to approve, in a code block under the ask.
let commandToApprove = """
Run this?
```sh
make deploy
```
"""

/// A summary marker the user's own prompt asks the agent to write.
let replyWithSummaryLine = """
Went through every handler and moved the validation to the boundary.

TL;DR: validation now happens once, at the boundary.

Let me know if you want the old checks kept as asserts.
"""
