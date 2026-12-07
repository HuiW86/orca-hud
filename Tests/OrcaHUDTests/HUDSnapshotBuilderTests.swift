import Foundation
import XCTest
@testable import OrcaHUDCore

final class HUDSnapshotBuilderTests: XCTestCase {
    func testGatesAndUnhandledInboxArePrioritizedInNeedsAttention() {
        let gate = OrcaGateInfo(
            id: "gate_1",
            title: "PR #73 上线拍板",
            status: "open",
            question: "选择 A 放行 / B 修 P1 / C 暂留",
            summary: nil,
            runId: "run_1"
        )
        let resolvedGate = OrcaGateInfo(
            id: "gate_2",
            title: "已关闭关卡",
            status: "resolved",
            question: nil,
            summary: nil,
            runId: "run_1"
        )
        let inboxMsg = OrcaInboxMessage(
            id: "msg_1",
            type: "worker_done",
            from: "term_1",
            to: "run:run_1",
            subject: "建议放行，无 P0",
            handled: false,
            body: "全量测试通过",
            payload: OrcaInboxPayload(taskId: "task_1", dispatchId: "ctx_1")
        )
        let handledMsg = OrcaInboxMessage(
            id: "msg_2",
            type: "worker_done",
            from: "term_2",
            to: "run:run_1",
            subject: "已处理消息",
            handled: true,
            body: "ok",
            payload: nil
        )
        let task = OrcaTaskInfo(id: "task_1", status: "completed", title: "Stage 3: Codex 审查")

        let snapshot = HUDSnapshotBuilder.build(
            orcaReachable: true,
            hosts: [HUDHostStatus(id: "local", name: "Mac", isLocal: true, isReachable: true, activeCount: 0)],
            bots: [],
            agentsByHost: [],
            gates: [gate, resolvedGate],
            inbox: [inboxMsg, handledMsg],
            workers: [],
            tasksById: ["task_1": task]
        )

        XCTAssertEqual(snapshot.needsAttention.count, 2)
        XCTAssertEqual(snapshot.needsAttention[0].kind, .gate)
        XCTAssertEqual(snapshot.needsAttention[0].title, "PR #73 上线拍板")
        XCTAssertEqual(snapshot.needsAttention[1].kind, .inbox)
        XCTAssertEqual(snapshot.needsAttention[1].title, "建议放行，无 P0")
        XCTAssertEqual(snapshot.needsAttention[1].subtitle, "Stage 3: Codex 审查")
        XCTAssertEqual(snapshot.attentionCount, 2)
    }

    func testBotsAndMultiHostAgentsAreBucketedCorrectly() {
        let waitingBot = OrcaBotInfo(
            id: "b1",
            name: "twitter-scout",
            displayName: "推特情报员",
            state: "waiting",
            status: nil,
            host: "local",
            environment: nil,
            unreadCount: 1,
            pendingCount: 2,
            lastMessage: "要不要对齐定时汇报时间？",
            summary: nil
        )
        let workingBot = OrcaBotInfo(
            id: "b2",
            name: "chief",
            displayName: "总管",
            state: "running",
            status: nil,
            host: "local",
            environment: nil,
            unreadCount: 0,
            pendingCount: 0,
            lastMessage: nil,
            summary: "正在协调多机任务"
        )
        let runningAgent = OrcaAgentInfo(
            orcaSessionId: "s1",
            kind: "chat",
            agent: "claude",
            state: "running",
            worktreeId: nil,
            workspace: "feat/hud",
            repo: "orca-hud",
            hostId: "vm-kvm-us",
            title: "实现菜单栏浮窗",
            lastAssistantMessage: nil
        )
        let doneAgent = OrcaAgentInfo(
            orcaSessionId: "s2",
            kind: "chat",
            agent: "codex",
            state: "done",
            worktreeId: nil,
            workspace: "main",
            repo: "prompt-hub",
            hostId: "local",
            title: "审查 PR #73",
            lastAssistantMessage: "建议放行"
        )

        let snapshot = HUDSnapshotBuilder.build(
            orcaReachable: true,
            hosts: [],
            bots: [waitingBot, workingBot],
            agentsByHost: [
                ("vm-kvm-us", [runningAgent]),
                ("Mac", [doneAgent])
            ],
            gates: [],
            inbox: [],
            workers: []
        )

        XCTAssertEqual(snapshot.needsAttention.count, 1)
        XCTAssertEqual(snapshot.needsAttention[0].title, "推特情报员")
        XCTAssertEqual(snapshot.needsAttention[0].badgeCount, 2)
        XCTAssertEqual(snapshot.attentionCount, 2)

        XCTAssertEqual(snapshot.working.count, 2)
        XCTAssertEqual(snapshot.working.map(\.hostLabel), ["local", "vm-kvm-us"])

        XCTAssertEqual(snapshot.idle.count, 1)
        XCTAssertEqual(snapshot.idle[0].statusLabel, "已完成")
    }

    func testCleanSnippetStripsMarkdownAndTruncates() {
        let raw = "  **重要**：\n第一行\n第二行  "
        XCTAssertEqual(HUDSnapshotBuilder.cleanSnippet(raw, maxLength: 50), "重要： 第一行 第二行")

        let long = String(repeating: "a", count: 100)
        let truncated = HUDSnapshotBuilder.cleanSnippet(long, maxLength: 10)
        XCTAssertEqual(truncated, "aaaaaaaaaa…")
    }
}
