import Testing
import Foundation
@testable import EmberKit

@MainActor
private final class EnvText {
    var text = ""
    func client() -> APIClient { APIClient(producerEnv: EnvFile(parsing: text)) }
}

struct ServerConnectionTests {
    @MainActor @Test func connectionReadsTheEnvAtInit() {
        let env = EnvText()
        env.text = "EMBER_SERVER_URL=http://a.test:3627\nEMBER_TOKEN=t\n"
        let c = ServerConnection(read: env.client)
        #expect(c.serverURL == URL(string: "http://a.test:3627"))
        #expect(c.client.token == "t")
    }

    @MainActor @Test func missingEnvIsUnconfigured() {
        let c = ServerConnection(envPath: URL(fileURLWithPath: "/nonexistent/producer.env"))
        #expect(c.serverURL == nil)
    }

    @MainActor @Test func reloadReportsAServerOrTokenChange() {
        let env = EnvText()
        env.text = "EMBER_SERVER_URL=http://a.test:3627\nEMBER_TOKEN=t\n"
        let c = ServerConnection(read: env.client)

        env.text += "EMBER_SOURCE=mbp\n"
        #expect(!c.reload())

        env.text = "EMBER_SERVER_URL=http://a.test:3627\nEMBER_TOKEN=u\n"
        #expect(c.reload())
        #expect(c.client.token == "u")

        env.text = "EMBER_SERVER_URL=http://b.test:3627\nEMBER_TOKEN=u\n"
        #expect(c.reload())
        #expect(c.serverURL == URL(string: "http://b.test:3627"))

        env.text = ""
        #expect(c.reload())
        #expect(c.serverURL == nil)
    }
}
