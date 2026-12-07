import Foundation
import XCTest
@testable import OrcaHUDCore

private final class MockOrcaRunner: OrcaCommandRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedCalls: [[String]] = []
    private let handler: ([String]) -> CLIExecutionResult

    init(handler: @escaping ([String]) -> CLIExecutionResult) {
        self.handler = handler
    }

    var calls: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return recordedCalls
    }

    private func record(_ arguments: [String]) {
        lock.lock()
        recordedCalls.append(arguments)
        lock.unlock()
    }

    func run(arguments: [String], timeout: TimeInterval) async -> CLIExecutionResult {
        record(arguments)
        return handler(arguments)
    }
}

final class HUDSnapshotBuilderTests: XCTestCase {
    func testGatesAndUnhandledInboxArePrioritizedInNeedsAttention() {
        let gate = OrcaGateInfo(
            id: "gate_1",
            taskId: "task_1",
            title: "PR #73 上线拍板",
            status: "open",
            question: "选择 A 放行 / B 修 P1 / C 暂留",
            summary: nil,
            runId: nil
        )
        let resolvedGate = OrcaGateInfo(
            id: "gate_2",
            title: "已关闭关卡",
            status: "resolved"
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
            body: "ok"
        )
        let missingHandledMsg = OrcaInboxMessage(
            id: "msg_3",
            type: "worker_done",
            from: "term_3",
            to: "run:run_1",
            subject: "缺少 handled 字段",
            handled: nil,
            body: "should ignore"
        )
        let workerTargetedMsg = OrcaInboxMessage(
            id: "msg_4",
            type: "status",
            from: "coord",
            to: "term_worker_99",
            subject: "发给 Worker 的消息",
            handled: false,
            body: "should ignore"
        )
        let task = OrcaTaskInfo(id: "task_1", status: "completed", title: "Stage 3: Codex 审查")

        let snapshot = HUDSnapshotBuilder.build(
            orcaReachable: true,
            hosts: [HUDHostStatus(id: "local", name: "Mac", isLocal: true, isReachable: true, activeCount: 0)],
            bots: [],
            agentsByHost: [],
            gates: [("run_1", gate), ("run_1", resolvedGate)],
            inbox: [inboxMsg, handledMsg, missingHandledMsg, workerTargetedMsg],
            workers: [],
            tasksById: ["task_1": task]
        )

        XCTAssertEqual(snapshot.needsAttention.count, 2)
        XCTAssertEqual(snapshot.needsAttention[0].kind, .gate)
        XCTAssertEqual(snapshot.needsAttention[0].title, "PR #73 上线拍板")
        XCTAssertTrue(snapshot.needsAttention[0].subtitle.contains("run_1"))
        XCTAssertEqual(snapshot.needsAttention[1].kind, .inbox)
        XCTAssertEqual(snapshot.needsAttention[1].title, "建议放行，无 P0")
        XCTAssertEqual(snapshot.attentionCount, 2)
    }

    func testBotsAndMultiHostAgentsAreBucketedCorrectly() {
        let waitingBot = OrcaBotInfo(
            id: "b1",
            name: "twitter-scout",
            displayName: "推特情报员",
            state: "waiting",
            server: "ubuntu-desktop",
            unreadCount: 1,
            pendingCount: 2,
            lastMessage: "要不要对齐定时汇报时间？",
            chats: [OrcaBotChatInfo(id: "chat_home_1", chatId: nil, title: "主聊天", unreadCount: 1, isHome: true)]
        )
        let pausedBot = OrcaBotInfo(
            id: "b3",
            name: "nightly",
            displayName: "夜间巡检",
            paused: true
        )
        let runningAgent = OrcaAgentInfo(
            orcaSessionId: "s1",
            kind: "chat",
            agent: "claude",
            state: "running",
            workspace: "feat/hud",
            repo: "orca-hud",
            hostId: "vm-kvm-us",
            title: "实现菜单栏浮窗"
        )
        let doneAgent = OrcaAgentInfo(
            orcaSessionId: "s2",
            kind: "chat",
            agent: "codex",
            state: "done",
            workspace: "main",
            repo: "prompt-hub",
            hostId: "local",
            title: "审查 PR #73",
            lastAssistantMessage: "建议放行"
        )

        let snapshot = HUDSnapshotBuilder.build(
            orcaReachable: true,
            hosts: [],
            bots: [waitingBot, pausedBot],
            agentsByHost: [
                ("vm-kvm-us", [runningAgent]),
                ("Mac", [doneAgent])
            ],
            gates: [],
            inbox: [],
            workers: []
        )

        XCTAssertEqual(snapshot.needsAttention.count, 1)
        XCTAssertEqual(snapshot.needsAttention[0].hostLabel, "ubuntu-desktop")
        XCTAssertEqual(snapshot.needsAttention[0].botChatIdForOpen, "chat_home_1")
        XCTAssertEqual(snapshot.attentionCount, 2)

        XCTAssertEqual(snapshot.working.count, 1)
        XCTAssertEqual(snapshot.working[0].hostLabel, "vm-kvm-us")

        XCTAssertEqual(snapshot.idle.count, 2)
        XCTAssertEqual(snapshot.idle[0].statusLabel, "已暂停")
        XCTAssertEqual(snapshot.idle[1].statusLabel, "已完成")
    }

    func testLargeStdoutAndStderrDoNotDeadlockRunner() async {
        let runner = SystemOrcaRunner(executablePath: "/usr/bin/python3")
        let script = """
        import sys
        sys.stdout.write('A' * 200000)
        sys.stderr.write('B' * 200000)
        sys.stdout.flush()
        sys.stderr.flush()
        """
        let result = await runner.run(arguments: ["-c", script], timeout: 4.0)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.stdout.count, 200000)
        XCTAssertEqual(result.stderr.count, 200000)
    }

    func testPartialFailureFlagsDegradedAndRetainsPreviousItems() async {
        let runner = MockOrcaRunner { args in
            if args == ["host", "list", "--json"] {
                let json = #"{"ok":true,"result":{"hosts":[{"kind":"local","name":"this machine","id":"local","machineName":"Mac"}]}}"#
                return CLIExecutionResult(exitCode: 0, stdout: Data(json.utf8), stderr: "")
            }
            return CLIExecutionResult(exitCode: 124, stdout: Data(), stderr: "timeout")
        }

        let prevItem = HUDItem(
            id: "inbox:msg_cached",
            kind: .inbox,
            bucket: .needsAttention,
            title: "缓存的待验收任务",
            subtitle: "Run run_1",
            hostLabel: "Orchestration",
            badgeCount: 1,
            statusLabel: "已完成 · 待验收"
        )
        let prevSnapshot = HUDSnapshot(
            updatedAt: Date().addingTimeInterval(-10),
            lastHealthyAt: Date().addingTimeInterval(-10),
            orcaReachable: true,
            errorMessage: nil,
            hosts: [],
            needsAttention: [prevItem],
            working: [],
            idle: []
        )

        let client = OrcaCLIClient(runner: runner)
        let next = await client.fetchSnapshot(previous: prevSnapshot)

        XCTAssertTrue(next.orcaReachable)
        XCTAssertTrue(next.isDegraded)
        XCTAssertNotNil(next.errorMessage)
        XCTAssertEqual(next.needsAttention.map(\.id), ["inbox:msg_cached"])
    }

    func testSixthRunGateIsNotDroppedAndOpenBotChatPassesChatId() async {
        let runner = MockOrcaRunner { args in
            switch args {
            case ["host", "list", "--json"]:
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"hosts":[{"kind":"local","name":"this machine","id":"local","machineName":"Mac"}]}}"#.utf8), stderr: "")
            case ["bot", "list", "--json"]:
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"bots":[],"unreachable":[]}}"#.utf8), stderr: "")
            case ["agent", "list", "--json"]:
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"agents":[],"truncated":true,"hostScope":{"hostIds":["local"],"omittedHostIds":["h2"]}}}"#.utf8), stderr: "")
            case ["orchestration", "worker-list", "--json"]:
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"workers":[]}}"#.utf8), stderr: "")
            case ["orchestration", "run-list", "--json"]:
                let runs = (1...6).map { #"{"id":"run_\#($0)","objective":"Run \#($0)"}"# }.joined(separator: ",")
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"runs":[\#(runs)]}}"#.utf8), stderr: "")
            case ["orchestration", "gate-list", "--run", "run_6", "--json"]:
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"runId":"run_6","gates":[{"id":"gate_6","taskId":"task_6","status":"open","question":"第 6 个 Run 审批"}]}}"#.utf8), stderr: "")
            case ["orchestration", "task-list", "--run", "run_6", "--json"]:
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"runId":"run_6","tasks":[{"id":"task_6","status":"in_progress","title":"第六个任务"}]}}"#.utf8), stderr: "")
            case ["bot", "chats", "--bot", "chief", "--json"]:
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"chats":[{"id":"chat_99","isHome":true}]}}"#.utf8), stderr: "")
            case ["bot", "chats", "open", "chat_99", "--bot", "chief"]:
                return CLIExecutionResult(exitCode: 0, stdout: Data(), stderr: "")
            default:
                if args.contains("gate-list") {
                    return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"gates":[]}}"#.utf8), stderr: "")
                }
                if args.contains("task-list") {
                    return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"tasks":[]}}"#.utf8), stderr: "")
                }
                if args.contains("inbox") {
                    return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"messages":[]}}"#.utf8), stderr: "")
                }
                return CLIExecutionResult(exitCode: 0, stdout: Data(), stderr: "")
            }
        }

        let client = OrcaCLIClient(runner: runner)
        let snapshot = await client.fetchSnapshot()

        XCTAssertEqual(snapshot.needsAttention.count, 1)
        XCTAssertEqual(snapshot.needsAttention[0].kind, .gate)
        XCTAssertEqual(snapshot.needsAttention[0].title, "第六个任务")
        XCTAssertTrue(snapshot.needsAttention[0].subtitle.contains("run_6"))
        XCTAssertTrue(snapshot.degradedSources.contains("agents:local(truncated)"))
        XCTAssertFalse(snapshot.degradedSources.contains("agents:omitted(1)"))

        await client.openBotChat(botName: "chief")
        XCTAssertTrue(runner.calls.contains(["bot", "chats", "open", "chat_99", "--bot", "chief"]))
    }

    func testTransientRemoteTimeoutDoesNotFlickerOrDropTasks() async {
        final class ToggleBox: @unchecked Sendable {
            private let lock = NSLock()
            var failRemote = false
            func get() -> Bool { lock.lock(); defer { lock.unlock() }; return failRemote }
            func set(_ v: Bool) { lock.lock(); failRemote = v; lock.unlock() }
        }
        let toggle = ToggleBox()

        let runner = MockOrcaRunner { args in
            switch args {
            case ["host", "list", "--json"]:
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"hosts":[{"kind":"local","name":"this machine","id":"local","machineName":"Mac"},{"kind":"environment","name":"vm-kvm-us-2","id":"env2"}]}}"#.utf8), stderr: "")
            case ["bot", "list", "--json"]:
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"bots":[],"unreachable":[{"name":"vm-kvm-us-2"}]}}"#.utf8), stderr: "")
            case ["agent", "list", "--json"]:
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"agents":[]}}"#.utf8), stderr: "")
            case ["orchestration", "worker-list", "--json"]:
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"workers":[]}}"#.utf8), stderr: "")
            case ["orchestration", "run-list", "--json"]:
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"runs":[]}}"#.utf8), stderr: "")
            case ["--environment", "vm-kvm-us-2", "agent", "list", "--json"]:
                if toggle.get() {
                    return CLIExecutionResult(exitCode: 124, stdout: Data(), stderr: "timeout")
                }
                return CLIExecutionResult(exitCode: 0, stdout: Data(#"{"ok":true,"result":{"agents":[{"orcaSessionId":"r1","agent":"claude","state":"running","repo":"dnote","workspace":"main","title":"转写任务"}]}}"#.utf8), stderr: "")
            default:
                return CLIExecutionResult(exitCode: 0, stdout: Data(), stderr: "")
            }
        }

        let client = OrcaCLIClient(runner: runner, offlineThreshold: 3)

        // Poll 1: healthy (even though bot list reported vm-kvm-us-2 unreachable, direct query succeeds!)
        let s1 = await client.fetchSnapshot()
        XCTAssertEqual(s1.working.count, 1)
        XCTAssertTrue(s1.hosts.first(where: { $0.name == "vm-kvm-us-2" })?.isReachable == true)

        // Poll 2 & 3: transient timeouts -> retained without flicker
        toggle.set(true)
        let s2 = await client.fetchSnapshot(previous: s1)
        XCTAssertEqual(s2.working.count, 1)
        XCTAssertTrue(s2.hosts.first(where: { $0.name == "vm-kvm-us-2" })?.isReachable == true)

        let s3 = await client.fetchSnapshot(previous: s2)
        XCTAssertEqual(s3.working.count, 1)
        XCTAssertTrue(s3.hosts.first(where: { $0.name == "vm-kvm-us-2" })?.isReachable == true)

        // Poll 4: 3rd consecutive failure -> transitions cleanly to offline
        let s4 = await client.fetchSnapshot(previous: s3)
        XCTAssertEqual(s4.working.count, 0)
        XCTAssertTrue(s4.hosts.first(where: { $0.name == "vm-kvm-us-2" })?.isReachable == false)
    }

    func testCleanSnippetStripsMarkdownAndTruncates() {
        let raw = "  **重要**：\n第一行\n第二行  "
        XCTAssertEqual(HUDSnapshotBuilder.cleanSnippet(raw, maxLength: 50), "重要： 第一行 第二行")

        let long = String(repeating: "a", count: 100)
        let truncated = HUDSnapshotBuilder.cleanSnippet(long, maxLength: 10)
        XCTAssertEqual(truncated, "aaaaaaaaaa…")
    }
}
