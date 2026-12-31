import Testing
import Foundation
@testable import EmberKit

struct ProducerInstallModelTests {
    @MainActor @Test func producerModelCachesSnapshotAndReportsFailures() async {
        let sm = FakeSMAppService()
        let svc = ProducerInstallService(sm: sm, runner: FailingForCodexRunner(),
            bundleMacOSDir: URL(fileURLWithPath: "/A/Contents/MacOS"), home: URL(fileURLWithPath: "/Users/x"),
            fileExists: { !$0.contains("/Library/LaunchAgents/") })
        let m = ProducerInstallModel(service: svc)
        #expect(m.snapshot == nil)
        await m.refresh()
        #expect(m.snapshot?.agents.count == 3)
        #expect(!m.isOn)
        await m.setEnabled(true)
        #expect(!m.isWorking)
        #expect(m.failure?.hasPrefix("Codex") == true)
        #expect(m.lastRunSucceeded == false)
        #expect(m.snapshot?.toggle == .partial)
        m.dismissFailure()
        #expect(m.failure == nil)
        #expect(m.snapshot?.toggle == .partial)
    }

    @MainActor @Test func producerModelTurnsOn() async {
        let svc = ProducerInstallService(sm: FakeSMAppService(), runner: FakeRunner(),
            bundleMacOSDir: URL(fileURLWithPath: "/A/Contents/MacOS"), home: URL(fileURLWithPath: "/Users/x"),
            fileExists: { $0.hasSuffix(".claude") })
        let m = ProducerInstallModel(service: svc)
        await m.setEnabled(true)
        #expect(m.isOn)
        #expect(m.failure == nil)
        #expect(m.lastRunSucceeded == true)
    }

    @MainActor @Test func producerModelRepairReRegistersTheStoppedAgent() async {
        let sm = FakeSMAppService()
        sm.statuses = ["com.ember.heartbeat.plist": .enabled]
        let runner = FakeRunner()
        runner.exitFor = { args in args.first == "print" && sm.registered.isEmpty ? 113 : 0 }
        let svc = ProducerInstallService(sm: sm, runner: runner,
            bundleMacOSDir: URL(fileURLWithPath: "/A/Contents/MacOS"), home: URL(fileURLWithPath: "/Users/x"),
            fileExists: { $0.hasSuffix(".claude") })
        let m = ProducerInstallModel(service: svc)
        await m.refresh()
        #expect(m.snapshot?.needsRepair == true)
        #expect(m.isOn)
        await m.repair()
        #expect(sm.registered == ["com.ember.heartbeat.plist"])
        #expect(m.snapshot?.needsRepair == false)
        #expect(m.lastRunSucceeded == true)
    }
}
