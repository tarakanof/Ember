import Testing
import Foundation
@testable import EmberKit

@MainActor
struct ConnectionTestModelTests {
    @MainActor
    private final class Server {
        private var waiting: [CheckedContinuation<ConnectionProbe.Result, Never>] = []
        private(set) var asked = 0

        func ask() async -> ConnectionProbe.Result {
            asked += 1
            let answer = await withCheckedContinuation { waiting.append($0) }
            return Task.isCancelled ? .unreachable : answer
        }

        func answer(_ result: ConnectionProbe.Result) { waiting.removeFirst().resume(returning: result) }
    }

    private let server = Server()

    private func model(env: String = "EMBER_TOKEN=x\n", patience: Duration = .seconds(60)) throws -> ConnectionTestModel {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("ember-connection-\(UUID().uuidString).env")
        try env.write(to: path, atomically: true, encoding: .utf8)
        let server = self.server
        return ConnectionTestModel(envStore: EnvFileStore(path: path), patience: patience) { _ in await server.ask() }
    }

    private func until(_ done: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !done() {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
    }

    private func finish(_ task: Task<Void, Never>, asked: Int, _ result: ConnectionProbe.Result) async throws {
        try await until { server.asked == asked }
        server.answer(result)
        await task.value
    }

    @Test func firstRefreshShowsProgressThenTheResult() async throws {
        let m = try model()
        let first = Task { await m.refresh() }
        try await until { server.asked == 1 }
        #expect(m.isTesting)
        #expect(m.tokenIsSet)
        try await finish(first, asked: 1, .connected(version: "1"))
        #expect(!m.isTesting)
        #expect(m.result == .connected(version: "1"))
    }

    @Test func laterRefreshKeepsTheResultOnScreen() async throws {
        let m = try model()
        try await finish(Task { await m.refresh() }, asked: 1, .connected(version: "1"))
        let again = Task { await m.refresh() }
        try await until { server.asked == 2 }
        #expect(!m.isTesting)
        #expect(m.result == .connected(version: "1"))
        try await finish(again, asked: 2, .unauthorized)
        #expect(m.result == .unauthorized)
    }

    @Test func slowRefreshShowsProgress() async throws {
        let m = try model(patience: .milliseconds(1))
        try await finish(Task { await m.refresh() }, asked: 1, .connected(version: "1"))
        let again = Task { await m.refresh() }
        try await until { m.isTesting }
        try await finish(again, asked: 2, .timedOut)
        #expect(!m.isTesting)
        #expect(m.result == .timedOut)
    }

    @Test func requestedTestShowsProgressAtOnce() async throws {
        let m = try model()
        try await finish(Task { await m.refresh() }, asked: 1, .connected(version: "1"))
        let test = Task { await m.test() }
        try await until { server.asked == 2 }
        #expect(m.isTesting)
        try await finish(test, asked: 2, .unreachable)
        #expect(!m.isTesting)
        #expect(m.result == .unreachable)
    }

    @Test func resetDropsTheResultAndTheAnswerStillOnItsWay() async throws {
        let m = try model()
        try await finish(Task { await m.refresh() }, asked: 1, .connected(version: "1"))
        let old = Task { await m.refresh() }
        try await until { server.asked == 2 }
        m.reset()
        #expect(m.result == nil)
        try await finish(old, asked: 2, .connected(version: "old"))
        #expect(m.result == nil)
        #expect(!m.isTesting)
    }

    @Test func leavingThePageKeepsTheTestGoing() async throws {
        let m = try model()
        let visit = Task { await m.refresh() }
        try await until { server.asked == 1 }
        visit.cancel()
        try await finish(visit, asked: 1, .connected(version: "1"))
        #expect(m.result == .connected(version: "1"))
        #expect(!m.isTesting)
    }
}
