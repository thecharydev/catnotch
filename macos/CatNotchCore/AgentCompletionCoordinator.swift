import Foundation

/// How AI agent completion notifications behave when parent sessions and sub-agents finish.
public enum AgentCompletionNotificationMode: String, Codable, CaseIterable, Sendable {
    case smart
    case all
    case mainOnly

    public var label: String {
        switch self {
        case .smart: "Smart"
        case .all: "All"
        case .mainOnly: "Main agent only"
        }
    }
}

/// A completion event emitted by a provider hook or session monitor.
public struct AgentCompletionEvent: Equatable, Sendable {
    public var app: AIApp
    public var providerLabel: String
    public var sessionId: String
    public var parentSessionId: String?
    public var agentId: String?
    public var taskName: String?
    public var projectName: String?
    public var dedupKey: String?
    public var isSubagent: Bool

    public init(
        app: AIApp,
        providerLabel: String,
        sessionId: String,
        parentSessionId: String? = nil,
        agentId: String? = nil,
        taskName: String? = nil,
        projectName: String? = nil,
        dedupKey: String? = nil,
        isSubagent: Bool = false
    ) {
        self.app = app
        self.providerLabel = providerLabel
        self.sessionId = sessionId
        self.parentSessionId = parentSessionId
        self.agentId = agentId
        self.taskName = taskName
        self.projectName = projectName
        self.dedupKey = dedupKey
        self.isSubagent = isSubagent || parentSessionId != nil
    }
}

/// Presentation payload for the Notch completion banner.
public struct AgentCompletionBanner: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case parent
        case subagent(count: Int)
    }

    public enum Accent: Equatable, Sendable {
        case success
        case muted
    }

    public var id: String
    public var kind: Kind
    public var accent: Accent
    public var title: String
    public var subtitle: String?
    public var providerLabel: String
    public var app: AIApp
    public var autoDismissAfter: TimeInterval
    public var rootSessionId: String

    public init(
        id: String,
        kind: Kind,
        accent: Accent,
        title: String,
        subtitle: String?,
        providerLabel: String,
        app: AIApp,
        autoDismissAfter: TimeInterval,
        rootSessionId: String
    ) {
        self.id = id
        self.kind = kind
        self.accent = accent
        self.title = title
        self.subtitle = subtitle
        self.providerLabel = providerLabel
        self.app = app
        self.autoDismissAfter = autoDismissAfter
        self.rootSessionId = rootSessionId
    }
}

/// Result of routing a completion event through `AgentCompletionCoordinator`.
public struct AgentCompletionDecision: Equatable, Sendable {
    public var banner: AgentCompletionBanner?
    public var playSound: Bool

    public init(banner: AgentCompletionBanner?, playSound: Bool) {
        self.banner = banner
        self.playSound = playSound
    }
}

/// Coordinates parent/sub-agent completion classification, nested hierarchy resolution,
/// event deduplication, and Smart-mode coalescing across independent sessions.
public final class AgentCompletionCoordinator {
    private struct SessionKey: Hashable {
        let app: AIApp
        let id: String
    }

    private struct DedupKey: Hashable {
        let app: AIApp
        let key: String
    }

    private struct CoalesceGroup {
        var count: Int
        var lastAt: Date
    }

    private let now: () -> Date
    private let coalesceWindow: TimeInterval
    private let dedupWindow: TimeInterval
    private let fallbackDedupWindow: TimeInterval
    private var parentOf: [SessionKey: String] = [:]
    private var groups: [SessionKey: CoalesceGroup] = [:]
    private var recentDedup: [DedupKey: Date] = [:]
    private var individualSeq: Int = 0

    public init(
        now: @escaping () -> Date = Date.init,
        coalesceWindow: TimeInterval = 3.0,
        dedupWindow: TimeInterval = 30.0,
        fallbackDedupWindow: TimeInterval = 2.0
    ) {
        self.now = now
        self.coalesceWindow = coalesceWindow
        self.dedupWindow = dedupWindow
        self.fallbackDedupWindow = fallbackDedupWindow
    }

    /// Records a known parent-child relationship for recursive root resolution.
    public func recordParent(childId: String, parentId: String, app: AIApp) {
        guard !childId.isEmpty, !parentId.isEmpty, childId != parentId else { return }
        parentOf[SessionKey(app: app, id: childId)] = parentId
    }

    /// Resolves the root parent session ID by walking recorded parent links with cycle protection.
    public func rootParent(of sessionId: String, app: AIApp) -> String {
        var current = sessionId
        var visited: Set<String> = [current]
        for _ in 0..<32 {
            guard let parent = parentOf[SessionKey(app: app, id: current)], !parent.isEmpty else { break }
            guard visited.insert(parent).inserted else { break }
            current = parent
        }
        return current
    }

    /// Clears deduplication state when a new turn begins for `sessionId`.
    public func noteTurnStarted(app: AIApp, sessionId: String) {
        guard !sessionId.isEmpty else { return }
        let fallbackPrefix = "fallback:\(sessionId):"
        let explicitKey = "explicit:\(sessionId)"
        recentDedup = recentDedup.filter {
            !($0.key.app == app && ($0.key.key.hasPrefix(fallbackPrefix) || $0.key.key == explicitKey))
        }
    }

    /// Evaluates a completion event and returns the banner/sound decision, or `nil` if suppressed/deduplicated.
    public func handle(
        _ event: AgentCompletionEvent,
        mode: AgentCompletionNotificationMode,
        currentBanner: AgentCompletionBanner?
    ) -> AgentCompletionDecision? {
        let timestamp = now()
        pruneExpired(at: timestamp)

        if let parent = event.parentSessionId, !parent.isEmpty, event.sessionId != parent {
            recordParent(childId: event.sessionId, parentId: parent, app: event.app)
        }

        if isDuplicate(event, at: timestamp) {
            return nil
        }

        let knownParent = event.parentSessionId ?? parentOf[SessionKey(app: event.app, id: event.sessionId)]
        let isSubagent = event.isSubagent || knownParent != nil
        let rootId: String = if let parent = knownParent, !parent.isEmpty {
            rootParent(of: parent, app: event.app)
        } else {
            rootParent(of: event.sessionId, app: event.app)
        }
        let rootKey = SessionKey(app: event.app, id: rootId)

        switch mode {
        case .mainOnly:
            if isSubagent { return nil }
            groups[rootKey] = nil
            return AgentCompletionDecision(
                banner: makeParentBanner(event, rootId: rootId),
                playSound: true
            )

        case .all:
            if isSubagent {
                individualSeq += 1
                let id = "subagent:\(event.app.rawValue):\(event.agentId ?? event.sessionId):\(individualSeq)"
                return AgentCompletionDecision(
                    banner: makeSubagentBanner(
                        id: id,
                        count: 1,
                        subtitle: Self.formatSubtitle(task: event.taskName, project: event.projectName),
                        event: event,
                        rootId: rootId
                    ),
                    playSound: true
                )
            }
            groups[rootKey] = nil
            return AgentCompletionDecision(
                banner: makeParentBanner(event, rootId: rootId),
                playSound: true
            )

        case .smart:
            if isSubagent {
                // Never let a late sub-agent completion clobber an active parent completion banner for the same session.
                if let currentBanner,
                   case .parent = currentBanner.kind,
                   currentBanner.app == event.app,
                   currentBanner.rootSessionId == rootId {
                    return nil
                }

                let nextCount: Int
                if let existing = groups[rootKey], timestamp.timeIntervalSince(existing.lastAt) <= coalesceWindow {
                    nextCount = existing.count + 1
                } else {
                    nextCount = 1
                }
                groups[rootKey] = CoalesceGroup(count: nextCount, lastAt: timestamp)

                let subtitle = nextCount == 1
                    ? Self.formatSubtitle(task: event.taskName, project: event.projectName)
                    : Self.formatGroupedSubtitle(project: event.projectName, latestTask: event.taskName)

                return AgentCompletionDecision(
                    banner: makeSubagentBanner(
                        id: "subagent-group:\(event.app.rawValue):\(rootId)",
                        count: nextCount,
                        subtitle: subtitle,
                        event: event,
                        rootId: rootId
                    ),
                    playSound: false
                )
            }

            // Parent completion supersedes any pending grouped sub-agent notifications for this session.
            groups[rootKey] = nil
            return AgentCompletionDecision(
                banner: makeParentBanner(event, rootId: rootId),
                playSound: true
            )
        }
    }

    private func makeParentBanner(_ event: AgentCompletionEvent, rootId: String) -> AgentCompletionBanner {
        AgentCompletionBanner(
            id: "parent:\(event.app.rawValue):\(rootId)",
            kind: .parent,
            accent: .success,
            title: "Session finished",
            subtitle: Self.formatSubtitle(task: event.taskName, project: event.projectName),
            providerLabel: event.providerLabel,
            app: event.app,
            autoDismissAfter: 5.0,
            rootSessionId: rootId
        )
    }

    private func makeSubagentBanner(
        id: String,
        count: Int,
        subtitle: String?,
        event: AgentCompletionEvent,
        rootId: String
    ) -> AgentCompletionBanner {
        let title = count == 1 ? "Sub-agent finished" : "\(count) sub-agents finished"
        return AgentCompletionBanner(
            id: id,
            kind: .subagent(count: count),
            accent: .muted,
            title: title,
            subtitle: subtitle,
            providerLabel: event.providerLabel,
            app: event.app,
            autoDismissAfter: 2.0,
            rootSessionId: rootId
        )
    }

    private func isDuplicate(_ event: AgentCompletionEvent, at timestamp: Date) -> Bool {
        if let explicit = event.dedupKey, !explicit.isEmpty {
            let key = DedupKey(app: event.app, key: "explicit:\(explicit)")
            if let last = recentDedup[key], timestamp.timeIntervalSince(last) < dedupWindow {
                return true
            }
            recentDedup[key] = timestamp
            return false
        }

        let roleTag = event.isSubagent ? "sub:\(event.agentId ?? event.sessionId)" : "main"
        let key = DedupKey(app: event.app, key: "fallback:\(event.sessionId):\(roleTag)")
        if let last = recentDedup[key], timestamp.timeIntervalSince(last) < fallbackDedupWindow {
            return true
        }
        recentDedup[key] = timestamp
        return false
    }

    private func pruneExpired(at timestamp: Date) {
        recentDedup = recentDedup.filter { timestamp.timeIntervalSince($0.value) < max(dedupWindow, fallbackDedupWindow) }
        groups = groups.filter { timestamp.timeIntervalSince($0.value.lastAt) <= coalesceWindow }
    }

    static func formatSubtitle(task: String?, project: String?) -> String? {
        let cleanTask = task?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanProject = project?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanTask.isEmpty && !cleanProject.isEmpty && cleanTask.caseInsensitiveCompare(cleanProject) != .orderedSame {
            return "\(cleanTask) • \(cleanProject)"
        }
        if !cleanTask.isEmpty { return cleanTask }
        if !cleanProject.isEmpty { return cleanProject }
        return nil
    }

    private static func formatGroupedSubtitle(project: String?, latestTask: String?) -> String? {
        let cleanProject = project?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanProject.isEmpty { return cleanProject }
        let cleanTask = latestTask?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return cleanTask.isEmpty ? nil : cleanTask
    }
}
