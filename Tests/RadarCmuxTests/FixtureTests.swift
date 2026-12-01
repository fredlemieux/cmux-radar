// MUTATION-VERIFIED: n/a — tests the shared fixtures, which Muter doesn't mutate
import Foundation
import Testing

enum FixtureTests {
    struct JSONBuilder {
        @Test func `a literal JSON can't hold fails the test`() {
            withKnownIssue {
                _ = json(["occurred": Date()])
            }
        }

        @Test func `nil becomes null inside a list`() {
            #expect(json(["options": [["description": nil] as [String: Any?]]]) == #"{"options":[{"description":null}]}"#)
        }
    }
}
