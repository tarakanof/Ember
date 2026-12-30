import Testing
@testable import EmberKit

struct ProducerAgentTests {
    @Test func linkStatusPathsMatchTheHelpers() {
        #expect(ProducerAgent.claude.linkStatusRelPath == ".config/ember/claude-producer.link.json")
        #expect(ProducerAgent.codex.linkStatusRelPath == ".config/ember/codex-producer.link.json")
        #expect(ProducerAgent.t3.linkStatusRelPath == ".config/ember/t3-producer.link.json")
        #expect(ProducerAgent.allCases.filter(\.listedWhenUndetected) == [.t3])
    }
}
