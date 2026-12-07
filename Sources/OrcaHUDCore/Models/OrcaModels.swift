import Foundation

// MARK: - Raw Orca CLI Envelopes

public struct OrcaEnvelope<T: Decodable>: Decodable {
    public let ok: Bool
    public let result: T?
}

public struct OrcaHostListResult: Decodable {
    public let hosts: [OrcaHostInfo]
}

public struct OrcaHostInfo: Decodable, Sendable, Equatable {
    public let kind: String
    public let name: String
    public let id: String
    public let selector: String?
    public let machineName: String?
    public let platform: String?
    public let connected: Bool?
}

public struct OrcaBotListResult: Decodable {
    public let bots: [OrcaBotInfo]
    public let unreachable: [OrcaUnreachableHost]?
}

public struct OrcaBotInfo: Decodable, Sendable, Equatable {
    public let id: String?
    public let name: String?
    public let displayName: String?
    public let state: String?
    public let status: String?
    public let host: String?
    public let environment: String?
    public let unreadCount: Int?
    public let pendingCount: Int?
    public let lastMessage: String?
    public let summary: String?

    public var resolvedName: String {
        displayName ?? name ?? id ?? "Bot"
    }

    public var resolvedState: String {
        (state ?? status ?? "idle").lowercased()
    }
}

public struct OrcaUnreachableHost: Decodable, Sendable, Equatable {
    public let name: String
}

public struct OrcaAgentListResult: Decodable {
    public let agents: [OrcaAgentInfo]
}

public struct OrcaAgentInfo: Decodable, Sendable, Equatable {
    public let orcaSessionId: String
    public let kind: String?
    public let agent: String?
    public let state: String?
    public let worktreeId: String?
    public let workspace: String?
    public let repo: String?
    public let hostId: String?
    public let title: String?
    public let lastAssistantMessage: String?

    public var normalizedState: String {
        (state ?? "idle").lowercased()
    }
}

public struct OrcaRunListResult: Decodable {
    public let runs: [OrcaRunInfo]
}

public struct OrcaRunInfo: Decodable, Sendable, Equatable {
    public let id: String
    public let objective: String?
    public let legacy: Bool?
}

public struct OrcaGateListResult: Decodable {
    public let gates: [OrcaGateInfo]
    public let runId: String?
}

public struct OrcaGateInfo: Decodable, Sendable, Equatable {
    public let id: String?
    public let title: String?
    public let status: String?
    public let question: String?
    public let summary: String?
    public let runId: String?
}

public struct OrcaInboxResult: Decodable {
    public let messages: [OrcaInboxMessage]
}

public struct OrcaInboxMessage: Decodable, Sendable, Equatable {
    public let id: String
    public let type: String?
    public let from: String?
    public let to: String?
    public let subject: String?
    public let handled: Bool?
    public let body: String?
    public let payload: OrcaInboxPayload?
}

public struct OrcaInboxPayload: Decodable, Sendable, Equatable {
    public let taskId: String?
    public let dispatchId: String?
}

public struct OrcaWorkerListResult: Decodable {
    public let workers: [OrcaWorkerInfo]
}

public struct OrcaWorkerInfo: Decodable, Sendable, Equatable {
    public let dispatchId: String
    public let taskId: String?
    public let state: String?
    public let host: String?
    public let asOf: String?
}

public struct OrcaTaskListResult: Decodable {
    public let tasks: [OrcaTaskInfo]
    public let runId: String?
}

public struct OrcaTaskInfo: Decodable, Sendable, Equatable {
    public let id: String
    public let status: String?
    public let title: String?
}

// MARK: - Unified HUD Domain Models

public enum HUDPriorityBucket: String, Sendable, Equatable {
    case needsAttention
    case working
    case idle
}

public enum HUDItemKind: String, Sendable, Equatable {
    case gate
    case inbox
    case bot
    case agent
    case worker
}

public struct HUDSubtask: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let statusText: String
    public let isRunning: Bool
    public let isFailed: Bool

    public init(id: String, title: String, statusText: String, isRunning: Bool, isFailed: Bool = false) {
        self.id = id
        self.title = title
        self.statusText = statusText
        self.isRunning = isRunning
        self.isFailed = isFailed
    }
}

public struct HUDItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let kind: HUDItemKind
    public let bucket: HUDPriorityBucket
    public let title: String
    public let subtitle: String
    public let alertMessage: String?
    public let hostLabel: String
    public let badgeCount: Int
    public let statusLabel: String
    public let botNameForOpen: String?
    public let subtasks: [HUDSubtask]

    public init(
        id: String,
        kind: HUDItemKind,
        bucket: HUDPriorityBucket,
        title: String,
        subtitle: String,
        alertMessage: String? = nil,
        hostLabel: String,
        badgeCount: Int = 0,
        statusLabel: String,
        botNameForOpen: String? = nil,
        subtasks: [HUDSubtask] = []
    ) {
        self.id = id
        self.kind = kind
        self.bucket = bucket
        self.title = title
        self.subtitle = subtitle
        self.alertMessage = alertMessage
        self.hostLabel = hostLabel
        self.badgeCount = badgeCount
        self.statusLabel = statusLabel
        self.botNameForOpen = botNameForOpen
        self.subtasks = subtasks
    }
}

public struct HUDHostStatus: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let isLocal: Bool
    public let isReachable: Bool
    public let activeCount: Int

    public init(id: String, name: String, isLocal: Bool, isReachable: Bool, activeCount: Int) {
        self.id = id
        self.name = name
        self.isLocal = isLocal
        self.isReachable = isReachable
        self.activeCount = activeCount
    }
}

public struct HUDSnapshot: Sendable, Equatable {
    public let updatedAt: Date
    public let orcaReachable: Bool
    public let errorMessage: String?
    public let hosts: [HUDHostStatus]
    public let needsAttention: [HUDItem]
    public let working: [HUDItem]
    public let idle: [HUDItem]

    public var attentionCount: Int {
        needsAttention.reduce(0) { $0 + max(1, $1.badgeCount) }
    }

    public static let empty = HUDSnapshot(
        updatedAt: Date(),
        orcaReachable: false,
        errorMessage: nil,
        hosts: [],
        needsAttention: [],
        working: [],
        idle: []
    )

    public init(
        updatedAt: Date,
        orcaReachable: Bool,
        errorMessage: String?,
        hosts: [HUDHostStatus],
        needsAttention: [HUDItem],
        working: [HUDItem],
        idle: [HUDItem]
    ) {
        self.updatedAt = updatedAt
        self.orcaReachable = orcaReachable
        self.errorMessage = errorMessage
        self.hosts = hosts
        self.needsAttention = needsAttention
        self.working = working
        self.idle = idle
    }
}

// MARK: - Snapshot Builder (Pure, Unit-Testable)

public enum HUDSnapshotBuilder {
    public static func build(
        updatedAt: Date = Date(),
        orcaReachable: Bool,
        errorMessage: String? = nil,
        hosts: [HUDHostStatus],
        bots: [OrcaBotInfo],
        agentsByHost: [(hostName: String, agents: [OrcaAgentInfo])],
        gates: [OrcaGateInfo],
        inbox: [OrcaInboxMessage],
        workers: [OrcaWorkerInfo],
        tasksById: [String: OrcaTaskInfo] = [:]
    ) -> HUDSnapshot {
        var attention: [HUDItem] = []
        var working: [HUDItem] = []
        var idle: [HUDItem] = []

        // 1. Open human decision gates (highest priority)
        for gate in gates {
            let st = (gate.status ?? "open").lowercased()
            guard st != "resolved" && st != "approved" && st != "closed" && st != "cancelled" else {
                continue
            }
            let gid = gate.id ?? UUID().uuidString
            attention.append(HUDItem(
                id: "gate:\(gid)",
                kind: .gate,
                bucket: .needsAttention,
                title: gate.title ?? "人工决策关卡",
                subtitle: gate.runId.map { "Run \($0)" } ?? "Orchestration Gate",
                alertMessage: cleanSnippet(gate.question ?? gate.summary ?? "等待你拍板决策"),
                hostLabel: "Orchestration",
                badgeCount: 1,
                statusLabel: "待拍板"
            ))
        }

        // 2. Unhandled orchestration inbox messages (worker_done / ask / blocked)
        for msg in inbox where msg.handled != true {
            let taskTitle = msg.payload?.taskId.flatMap { tasksById[$0]?.title }
            let typeLabel: String
            switch (msg.type ?? "").lowercased() {
            case "ask", "question", "decision":
                typeLabel = "等你回复"
            case "worker_done":
                typeLabel = "已完成 · 待验收"
            case "worker_failed", "error":
                typeLabel = "异常 · 待处理"
            default:
                typeLabel = "待处理"
            }

            attention.append(HUDItem(
                id: "inbox:\(msg.id)",
                kind: .inbox,
                bucket: .needsAttention,
                title: msg.subject ?? taskTitle ?? "编排汇报",
                subtitle: taskTitle ?? msg.to ?? "Orchestration",
                alertMessage: cleanSnippet(msg.body ?? msg.subject ?? ""),
                hostLabel: "Orchestration",
                badgeCount: 1,
                statusLabel: typeLabel
            ))
        }

        // 3. Bots
        for bot in bots {
            let state = bot.resolvedState
            let pending = (bot.pendingCount ?? 0)
            let unread = (bot.unreadCount ?? 0)
            let host = bot.environment ?? bot.host ?? "local"
            let name = bot.resolvedName

            if pending > 0 || state == "waiting" || state == "blocked" || state == "needs_input" || state == "error" {
                attention.append(HUDItem(
                    id: "bot:\(bot.id ?? name)",
                    kind: .bot,
                    bucket: .needsAttention,
                    title: name,
                    subtitle: unread > 0 ? "未读 \(unread) · 主聊天" : "主聊天",
                    alertMessage: cleanSnippet(bot.lastMessage ?? bot.summary ?? "等待你处理"),
                    hostLabel: host,
                    badgeCount: max(1, pending),
                    statusLabel: "\(max(1, pending)) 等你",
                    botNameForOpen: name
                ))
            } else if state == "running" || state == "working" || state == "replying" || state == "active" {
                working.append(HUDItem(
                    id: "bot:\(bot.id ?? name)",
                    kind: .bot,
                    bucket: .working,
                    title: name,
                    subtitle: cleanSnippet(bot.summary ?? "正在回复 · 主聊天"),
                    hostLabel: host,
                    badgeCount: unread,
                    statusLabel: "正在干活",
                    botNameForOpen: name
                ))
            } else {
                idle.append(HUDItem(
                    id: "bot:\(bot.id ?? name)",
                    kind: .bot,
                    bucket: .idle,
                    title: name,
                    subtitle: cleanSnippet(bot.summary ?? "空闲"),
                    hostLabel: host,
                    badgeCount: unread,
                    statusLabel: "空闲",
                    botNameForOpen: name
                ))
            }
        }

        // 4. Multi-host Agents
        for (hostName, agents) in agentsByHost {
            for agent in agents {
                let state = agent.normalizedState
                let repoAndBranch = [agent.repo, agent.workspace]
                    .compactMap { $0 }
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                let title = (agent.title?.isEmpty == false) ? agent.title! : (repoAndBranch.isEmpty ? (agent.agent ?? "Agent") : repoAndBranch)
                let agentTag = agent.agent ?? "agent"
                let subtitle = repoAndBranch.isEmpty ? agentTag : "\(agentTag) · \(repoAndBranch)"

                if state == "waiting" || state == "blocked" || state == "needs_approval" || state == "error" || state == "failed" {
                    attention.append(HUDItem(
                        id: "agent:\(hostName):\(agent.orcaSessionId)",
                        kind: .agent,
                        bucket: .needsAttention,
                        title: title,
                        subtitle: subtitle,
                        alertMessage: cleanSnippet(agent.lastAssistantMessage ?? "等待确认或出现错误"),
                        hostLabel: hostName,
                        badgeCount: 1,
                        statusLabel: state == "error" || state == "failed" ? "异常" : "等你确认"
                    ))
                } else if state == "running" || state == "working" || state == "streaming" || state == "in_progress" {
                    working.append(HUDItem(
                        id: "agent:\(hostName):\(agent.orcaSessionId)",
                        kind: .agent,
                        bucket: .working,
                        title: title,
                        subtitle: subtitle,
                        hostLabel: hostName,
                        statusLabel: "运行中"
                    ))
                } else {
                    idle.append(HUDItem(
                        id: "agent:\(hostName):\(agent.orcaSessionId)",
                        kind: .agent,
                        bucket: .idle,
                        title: title,
                        subtitle: subtitle,
                        hostLabel: hostName,
                        statusLabel: state == "done" ? "已完成" : "空闲"
                    ))
                }
            }
        }

        // 5. Running / failed orchestration workers grouped if active
        let activeWorkers = workers.filter {
            let s = ($0.state ?? "").lowercased()
            return s == "running" || s == "starting" || s == "waiting" || s == "blocked"
        }
        if !activeWorkers.isEmpty {
            let subtasks = activeWorkers.map { w in
                let title = w.taskId.flatMap { tasksById[$0]?.title } ?? w.dispatchId
                let st = (w.state ?? "running").lowercased()
                return HUDSubtask(
                    id: w.dispatchId,
                    title: title,
                    statusText: "\(w.host ?? "local") · \(st)",
                    isRunning: st == "running" || st == "starting",
                    isFailed: st == "failed"
                )
            }
            working.insert(HUDItem(
                id: "orchestration:active-workers",
                kind: .worker,
                bucket: .working,
                title: "多模型编排任务",
                subtitle: "\(activeWorkers.count) 个 Worker 正在执行",
                hostLabel: "Orchestration",
                badgeCount: activeWorkers.count,
                statusLabel: "运行中",
                subtasks: subtasks
            ), at: 0)
        }

        return HUDSnapshot(
            updatedAt: updatedAt,
            orcaReachable: orcaReachable,
            errorMessage: errorMessage,
            hosts: hosts,
            needsAttention: attention,
            working: working,
            idle: idle
        )
    }

    public static func cleanSnippet(_ raw: String, maxLength: Int = 90) -> String {
        let collapsed = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count > maxLength else { return collapsed }
        return String(collapsed.prefix(maxLength)) + "…"
    }
}
