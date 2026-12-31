import Foundation
import Observation

@MainActor
@Observable
public final class ConnectionTestModel {
    public private(set) var result: ConnectionProbe.Result?
    public private(set) var tokenIsSet = false
    public private(set) var isTesting = false

    private let envStore: EnvFileStore
    private let patience: Duration
    private let probe: @Sendable (APIClient) async -> ConnectionProbe.Result
    @ObservationIgnored private var run = 0

    public init(envStore: EnvFileStore, patience: Duration = .seconds(1),
                probe: @escaping @Sendable (APIClient) async -> ConnectionProbe.Result = { await ConnectionProbe.run($0) }) {
        self.envStore = envStore
        self.patience = patience
        self.probe = probe
    }

    public func test() async { await start(showsProgress: true) }

    public func refresh() async { await start(showsProgress: result == nil) }

    public func reset() {
        run += 1
        result = nil
        isTesting = false
    }

    private func start(showsProgress: Bool) async {
        run += 1
        let current = run
        if showsProgress { isTesting = true }
        await Task { await finish(current) }.value
    }

    private func finish(_ current: Int) async {
        let slow = Task { [patience] in
            try? await Task.sleep(for: patience)
            if !Task.isCancelled, current == run { isTesting = true }
        }
        defer { slow.cancel() }
        let file = await envStore.read()
        guard current == run else { return }
        tokenIsSet = ConnectionSettings.tokenIsSet(in: file)
        let answer = await probe(APIClient(producerEnv: file))
        guard current == run else { return }
        result = answer
        isTesting = false
    }
}
