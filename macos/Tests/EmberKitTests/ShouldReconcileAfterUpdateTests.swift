import Testing
@testable import EmberKit

struct ShouldReconcileAfterUpdateTests {
    @Test func shouldReconcileWhenNoPriorVersionRecorded() {
        #expect(shouldReconcileAfterUpdate(currentVersion: "1.0", lastReconciledVersion: nil) == true)
    }

    @Test func shouldNotReconcileWhenVersionUnchanged() {
        #expect(shouldReconcileAfterUpdate(currentVersion: "1.0", lastReconciledVersion: "1.0") == false)
    }
}
