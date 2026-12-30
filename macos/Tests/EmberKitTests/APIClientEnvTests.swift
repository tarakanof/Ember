import Testing
import Foundation
@testable import EmberKit

struct APIClientEnvTests {
    @Test func emptyTokenBecomesNil() {
        let env = EnvFile(parsing: "EMBER_SERVER_URL=http://h\nEMBER_TOKEN=\n")
        let c = APIClient(producerEnv: env)
        #expect(c.baseURL == URL(string: "http://h"))
        #expect(c.token == nil)
    }

    @Test func autoServerURLHasNoBaseURL() {
        let c = APIClient(producerEnv: EnvFile(parsing: "EMBER_SERVER_URL=auto\nEMBER_TOKEN=t\n"))
        #expect(c.baseURL == nil)
        #expect(c.token == "t")
    }
}
