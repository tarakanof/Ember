public enum DashboardPage: String, CaseIterable, Sendable {
    case today, focus, agents, dayClock

    public var feeds: [Feed] {
        switch self {
        case .today: [.stats, .activity, .meetings, .dayState, .weather]
        case .focus: [.stats, .heatmap]
        case .agents: [.usage, .activity]
        case .dayClock: [.dayState, .dayHistory, .dayWeeks]
        }
    }
}
