import CryptoKit
import Testing
import Foundation
@testable import EmberKit

private let heartbeat = "com.ember.heartbeat.plist"
private let codex = "com.ember.codex.plist"

private func service(_ sm: FakeSMAppService, _ runner: FakeRunner) -> ProducerInstallService {
    ProducerInstallService(sm: sm, runner: runner,
        bundleMacOSDir: URL(fileURLWithPath: "/A/Contents/MacOS"), home: URL(fileURLWithPath: "/Users/x"),
        fileExists: { !$0.hasSuffix("/.t3") && !$0.contains("/Library/LaunchAgents/") }, uid: 501)
}

private func runner(notLoaded labels: Set<String>) -> FakeRunner {
    let r = FakeRunner()
    r.exitFor = { args in
        guard args.first == "print", let target = args.last else { return 0 }
        return labels.contains { target.hasSuffix("/" + $0) } ? 113 : 0
    }
    return r
}

struct ProducerReconcileTests {
    @Test func reconcileReasonMatrix() {
        #expect(reconcileReason(registration: .enabled, liveness: .running, bundleChanged: false) == nil)
        #expect(reconcileReason(registration: .enabled, liveness: .notLoaded, bundleChanged: false) == .notRunning)
        #expect(reconcileReason(registration: .enabled, liveness: .stuck, bundleChanged: false) == .stuck)
        #expect(reconcileReason(registration: .enabled, liveness: .running, bundleChanged: true) == .bundleChanged)
        #expect(reconcileReason(registration: .enabled, liveness: .notLoaded, bundleChanged: true) == .bundleChanged)
        for reg in [AgentRegistration.notRegistered, .requiresApproval, .notFound] {
            #expect(reconcileReason(registration: reg, liveness: .notLoaded, bundleChanged: true) == nil)
            #expect(reconcileReason(registration: reg, liveness: .stuck, bundleChanged: false) == nil)
        }
    }

    @MainActor @Test func livenessProbesLaunchctlPrintForTheAgentsLabel() {
        let sm = FakeSMAppService(); sm.statuses = [heartbeat: .enabled]
        let r = FakeRunner()
        _ = service(sm, r).agentState(.claude)
        #expect(r.calls.map(\.0) == ["/bin/launchctl"])
        #expect(r.calls.map(\.1) == [["print", "gui/501/com.ember.heartbeat"]])
    }

    @MainActor @Test func enabledButUnloadedAgentIsNotRunning() {
        let sm = FakeSMAppService(); sm.statuses = [heartbeat: .enabled, codex: .enabled]
        let svc = service(sm, runner(notLoaded: ["com.ember.heartbeat"]))
        #expect(svc.agentState(.claude) == .notRunning)
        #expect(svc.agentState(.codex) == .on)
        #expect(svc.toggleState() == .on)
    }

    @MainActor @Test func agentsThatAreNotEnabledAreNeverProbed() {
        let sm = FakeSMAppService(); sm.statuses = [heartbeat: .notRegistered, codex: .requiresApproval]
        let r = FakeRunner()
        let svc = service(sm, r)
        #expect(svc.agentState(.claude) == .off)
        #expect(svc.agentState(.codex) == .needsApproval)
        #expect(r.calls.isEmpty)
    }

    @MainActor @Test func aFailingProbeCountsAsLoaded() {
        final class ThrowingRunner: ProducerCommandRunning {
            func run(executable: String, arguments: [String]) throws -> CommandResult {
                throw NSError(domain: "x", code: 1)
            }
        }
        let sm = FakeSMAppService(); sm.statuses = [heartbeat: .enabled]
        let svc = ProducerInstallService(sm: sm, runner: ThrowingRunner(),
            bundleMacOSDir: URL(fileURLWithPath: "/A/Contents/MacOS"), home: URL(fileURLWithPath: "/Users/x"),
            fileExists: { !$0.contains("/Library/LaunchAgents/") }, uid: 501)
        #expect(svc.agentState(.claude) == .on)
    }

    @MainActor @Test func snapshotFlagsRepairWhenAnAgentIsNotRunning() async {
        let sm = FakeSMAppService(); sm.statuses = [heartbeat: .enabled, codex: .enabled]
        let svc = service(sm, runner(notLoaded: ["com.ember.codex"]))
        let snap = await svc.snapshot()
        #expect(snap.needsRepair)
        #expect(snap.agents.map(\.state) == [.on, .notRunning, .off])
    }

    @MainActor @Test func reconcileReRegistersOnlyTheUnloadedEnabledAgent() async {
        let sm = FakeSMAppService(); sm.statuses = [heartbeat: .enabled, codex: .enabled]
        let outcomes = await service(sm, runner(notLoaded: ["com.ember.heartbeat"])).reconcile(bundleChanged: false)
        #expect(sm.unregistered == [heartbeat])
        #expect(sm.registered == [heartbeat])
        #expect(outcomes.map(\.agent) == [.claude])
        #expect(outcomes.map(\.reason) == [.notRunning])
        #expect(outcomes.allSatisfy { $0.error == nil })
    }

    @MainActor @Test func reconcileAfterAnUpdateCyclesEveryEnabledAgent() async {
        let sm = FakeSMAppService(); sm.statuses = [heartbeat: .enabled, codex: .notRegistered]
        let r = FakeRunner()
        let outcomes = await service(sm, r).reconcile(bundleChanged: true)
        #expect(sm.unregistered == [heartbeat])
        #expect(sm.registered == [heartbeat])
        #expect(outcomes.map(\.reason) == [.bundleChanged])
        #expect(r.calls.isEmpty)
    }

    @MainActor @Test func reconcileWithEverythingHealthyDoesNothing() async {
        let sm = FakeSMAppService(); sm.statuses = [heartbeat: .enabled, codex: .enabled]
        let outcomes = await service(sm, FakeRunner()).reconcile(bundleChanged: false)
        #expect(outcomes.isEmpty)
        #expect(sm.registered.isEmpty && sm.unregistered.isEmpty)
    }

    @MainActor @Test func reconcileReportsAFailedRegistrationAndKeepsGoing() async {
        let sm = FakeSMAppService(); sm.statuses = [heartbeat: .enabled, codex: .enabled]
        sm.registerError = NSError(domain: "x", code: 1)
        let outcomes = await service(sm, FakeRunner()).reconcile(bundleChanged: true)
        #expect(outcomes.map(\.agent) == [.claude, .codex])
        #expect(outcomes.allSatisfy { $0.error != nil })
    }

    @MainActor @Test func repairStillRegistersWhenUnregisterThrows() async {
        let sm = FakeSMAppService(); sm.statuses = [heartbeat: .enabled, codex: .enabled]
        sm.unregisterError = NSError(domain: "x", code: 1)
        let outcomes = await service(sm, runner(notLoaded: ["com.ember.heartbeat"])).repairAll()
        #expect(sm.registered == [heartbeat])
        #expect(outcomes.map(\.agent) == [.claude])
        #expect(outcomes.allSatisfy { $0.error == nil })
    }

    @Test func launchdProbeOnlyTreatsNoSuchServiceAsNotLoaded() {
        #expect(launchdProbe(CommandResult(exitCode: 0, stdout: "gui/501/x = {", stderr: "")) == .loaded)
        #expect(launchdProbe(CommandResult(exitCode: 113, stdout: "", stderr: "")) == .notLoaded)
        #expect(launchdProbe(CommandResult(exitCode: 1, stdout: "",
            stderr: "Bad request.\nCould not find service \"com.ember.heartbeat\" in domain for user gui: 501")) == .notLoaded)
        #expect(launchdProbe(CommandResult(exitCode: 1, stdout: "", stderr: "Operation not permitted")) == .unknown)
        #expect(launchdProbe(CommandResult(exitCode: 64, stdout: "Usage: launchctl …", stderr: "")) == .unknown)
    }

    @MainActor @Test func anUnknownProbeFailureNeverReRegisters() async {
        let sm = FakeSMAppService(); sm.statuses = [heartbeat: .enabled, codex: .enabled]
        let r = FakeRunner()
        r.exitFor = { args in args.first == "print" ? 1 : 0 }
        let svc = service(sm, r)
        #expect(svc.agentState(.claude) == .on)
        #expect(await svc.reconcile(bundleChanged: false).isEmpty)
        #expect(sm.registered.isEmpty)
    }

    @Test func fingerprintIsRecordedOnlyAfterAFullySuccessfulUpdateReconcile() {
        let ok = ReconcileOutcome(agent: .claude, reason: .bundleChanged, error: nil)
        let failed = ReconcileOutcome(agent: .codex, reason: .bundleChanged, error: NSError(domain: "x", code: 1))
        #expect(shouldRecordFingerprint(bundleChanged: true, outcomes: [ok]))
        #expect(shouldRecordFingerprint(bundleChanged: true, outcomes: []))
        #expect(!shouldRecordFingerprint(bundleChanged: true, outcomes: [ok, failed]))
        #expect(!shouldRecordFingerprint(bundleChanged: false, outcomes: [ok]))
    }

    @MainActor @Test func repairAllReRegistersNotRunningAgents() async {
        let sm = FakeSMAppService(); sm.statuses = [heartbeat: .enabled, codex: .enabled]
        let outcomes = await service(sm, runner(notLoaded: ["com.ember.codex"])).repairAll()
        #expect(sm.registered == [codex])
        #expect(outcomes.map(\.agent) == [.codex])
    }

    @Test func fingerprintChangesWhenOnlyAHelperChanges() {
        let a = producerBundleFingerprint(version: "0.28.0", build: "1", helperDigests: ["aa", "bb"])
        let b = producerBundleFingerprint(version: "0.28.0", build: "1", helperDigests: ["aa", "cc"])
        #expect(a != b)
        #expect(a == producerBundleFingerprint(version: "0.28.0", build: "1", helperDigests: ["aa", "bb"]))
    }

    @Test func fingerprintChangesWithVersionOrBuild() {
        let base = producerBundleFingerprint(version: "0.28.0", build: "1", helperDigests: ["aa"])
        #expect(base != producerBundleFingerprint(version: "0.28.1", build: "1", helperDigests: ["aa"]))
        #expect(base != producerBundleFingerprint(version: "0.28.0", build: "2", helperDigests: ["aa"]))
        #expect(shouldReconcileAfterUpdate(currentVersion: base, lastReconciledVersion: "1"))
    }

    @Test func fileDigestIncludesEveryChunkAndThePartialTail() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var payload = Data(repeating: 0x42, count: 2 * 1024 * 1024)
        payload.append(contentsOf: [1, 2, 3])
        try payload.write(to: file)
        let expected = SHA256.hash(data: payload).prefix(8).map { String(format: "%02x", $0) }.joined()
        #expect(fileDigest(file) == expected)
    }

    @Test func bundleFingerprintHashesTheBundledHelpersAndPlists() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("fp-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        let macos = app.appendingPathComponent("Contents/MacOS")
        let agents = app.appendingPathComponent("Contents/Library/LaunchAgents")
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        for agent in ProducerAgent.allCases {
            try Data("bin-\(agent)".utf8).write(to: macos.appendingPathComponent(agent.binaryName))
            try Data("plist-\(agent)".utf8).write(to: agents.appendingPathComponent(agent.plistName))
        }
        let first = bundleFingerprint(appURL: app, version: "0.28.0", build: "1")
        #expect(first == bundleFingerprint(appURL: app, version: "0.28.0", build: "1"))

        try Data("bin-rebuilt".utf8).write(to: macos.appendingPathComponent(ProducerAgent.claude.binaryName))
        #expect(first != bundleFingerprint(appURL: app, version: "0.28.0", build: "1"))
    }
}
