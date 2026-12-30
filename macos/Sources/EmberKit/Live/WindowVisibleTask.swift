import SwiftUI

private struct WindowVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    public var windowVisible: Bool {
        get { self[WindowVisibleKey.self] }
        set { self[WindowVisibleKey.self] = newValue }
    }
}

extension View {
    public func taskWhileVisible<ID: Equatable>(id: ID = 0, _ work: @escaping @MainActor () async -> Void) -> some View {
        modifier(TaskWhileVisible(id: id, work: work))
    }

    public func repeatsWhileVisible<ID: Equatable>(
        every interval: Duration, id: ID = 0, when enabled: Bool = true, startsAfterWait: Bool = false,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        _ work: @escaping @MainActor () async -> Void) -> some View {
        modifier(RepeatsWhileVisible(interval: interval, id: id, enabled: enabled, startsAfterWait: startsAfterWait,
                                     sleep: sleep, work: work))
    }
}

private struct VisibleID<ID: Equatable>: Equatable {
    let id: ID
    let visible: Bool
    var enabled = true
}

private struct TaskWhileVisible<ID: Equatable>: ViewModifier {
    let id: ID
    let work: @MainActor () async -> Void
    @Environment(\.windowVisible) private var visible

    func body(content: Content) -> some View {
        content.task(id: VisibleID(id: id, visible: visible)) {
            guard visible else { return }
            await work()
        }
    }
}

private struct RepeatsWhileVisible<ID: Equatable>: ViewModifier {
    let interval: Duration
    let id: ID
    let enabled: Bool
    let startsAfterWait: Bool
    let sleep: @MainActor (Duration) async throws -> Void
    let work: @MainActor () async -> Void
    @Environment(\.windowVisible) private var visible
    @State private var wasHidden = false

    func body(content: Content) -> some View {
        content.task(id: VisibleID(id: id, visible: visible, enabled: enabled)) {
            guard visible else {
                wasHidden = true
                return
            }
            guard enabled else { return }
            var waits = startsAfterWait && !wasHidden
            wasHidden = false
            while !Task.isCancelled {
                if !waits { await work() }
                waits = false
                do { try await sleep(interval) } catch { return }
            }
        }
    }
}

public struct WindowPeriodicSchedule: TimelineSchedule {
    let interval: TimeInterval
    let windowVisible: Bool

    public init(interval: TimeInterval, windowVisible: Bool) {
        self.interval = interval
        self.windowVisible = windowVisible
    }

    public func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        guard windowVisible else { return AnySequence([startDate]) }
        return AnySequence(PeriodicTimelineSchedule(from: startDate, by: interval).entries(from: startDate, mode: mode))
    }
}
