// MUTATION-VERIFIED: n/a — RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
@testable import RadarApp
import RadarCmux
import Testing

enum ConnectionNoticeTests {
    struct Messages {
        @Test func `says nothing while connected`() {
            #expect(connectionMessage(.connected) == nil)
        }

        @Test func `says nothing while connecting`() {
            #expect(connectionMessage(.connecting) == nil)
        }

        @Test func `explains a refusal`() {
            #expect(connectionMessage(.refused("Access denied"))?.title == "cmux isn't letting Radar connect")
        }

        @Test func `tells the user to pick Automation mode`() {
            #expect(connectionMessage(.refused("Access denied"))?.steps.contains("Set Socket Control Mode to \"Automation mode\".") == true)
        }

        @Test func `keeps cmux's own words for troubleshooting`() {
            #expect(connectionMessage(.refused("Access denied"))?.detail == "Access denied")
        }

        @Test func `asks for cmux to be started when there is no socket`() {
            #expect(connectionMessage(.unavailable("No such file or directory"))?.title == "cmux isn't running")
        }
    }
}
