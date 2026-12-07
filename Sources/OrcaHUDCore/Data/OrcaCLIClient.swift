import Darwin
import Foundation

public struct CLIExecutionResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: String

    public init(exitCode: Int32, stdout: Data, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public protocol OrcaCommandRunner: Sendable {
    func run(arguments: [String], timeout: TimeInterval) async -> CLIExecutionResult
}

/// Thread-safe box to hold a running Process reference for cancellation & timeout handling.
private final class ProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func set(_ process: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { return false }
        self.process = process
        return true
    }

    func terminateBounded() {
        lock.lock()
        cancelled = true
        let proc = process
        lock.unlock()

        guard let proc, proc.isRunning else { return }
        proc.terminate()
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Data()

    func set(_ data: Data) {
        lock.lock()
        value = data
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// Thread-safe consecutive failure tracker per remote host to prevent UI flicker on transient network jitter.
private final class RemoteFailureTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    func recordSuccess(host: String) {
        lock.lock()
        counts[host] = 0
        lock.unlock()
    }

    func recordFailure(host: String) -> Int {
        lock.lock()
        let next = (counts[host] ?? 0) + 1
        counts[host] = next
        lock.unlock()
        return next
    }
}

public final class SystemOrcaRunner: OrcaCommandRunner, Sendable {
    public let executablePath: String

    public init(executablePath: String? = nil) {
        if let path = executablePath {
            self.executablePath = path
        } else {
            let candidates = [
                "/opt/homebrew/bin/orca",
                "/usr/local/bin/orca",
                "\(NSHomeDirectory())/.local/bin/orca"
            ]
            self.executablePath = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) ?? "/opt/homebrew/bin/orca"
        }
    }

    public func run(arguments: [String], timeout: TimeInterval = 8.0) async -> CLIExecutionResult {
        let box = ProcessBox()
        let execPath = self.executablePath

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: execPath)
                    process.arguments = arguments

                    var env = ProcessInfo.processInfo.environment
                    let extraPaths = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                    env["PATH"] = extraPaths + ":" + (env["PATH"] ?? "")
                    process.environment = env

                    let outPipe = Pipe()
                    let errPipe = Pipe()
                    process.standardOutput = outPipe
                    process.standardError = errPipe

                    guard box.set(process) else {
                        continuation.resume(returning: CLIExecutionResult(
                            exitCode: -2,
                            stdout: Data(),
                            stderr: "Cancelled before launch"
                        ))
                        return
                    }

                    let exitSem = DispatchSemaphore(value: 0)
                    process.terminationHandler = { _ in exitSem.signal() }

                    do {
                        try process.run()
                    } catch {
                        continuation.resume(returning: CLIExecutionResult(
                            exitCode: -1,
                            stdout: Data(),
                            stderr: error.localizedDescription
                        ))
                        return
                    }

                    // Drain stdout & stderr concurrently BEFORE waiting for exit to prevent 64KB pipe deadlock.
                    let ioGroup = DispatchGroup()
                    let stdoutBox = DataBox()
                    let stderrBox = DataBox()

                    ioGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        stdoutBox.set(outPipe.fileHandleForReading.readDataToEndOfFile())
                        ioGroup.leave()
                    }

                    ioGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        stderrBox.set(errPipe.fileHandleForReading.readDataToEndOfFile())
                        ioGroup.leave()
                    }

                    let timedOut = exitSem.wait(timeout: .now() + timeout) == .timedOut
                    if timedOut {
                        let pid = process.processIdentifier
                        process.terminate()
                        if exitSem.wait(timeout: .now() + 0.5) == .timedOut && process.isRunning {
                            kill(pid, SIGKILL)
                            _ = exitSem.wait(timeout: .now() + 0.5)
                        }
                        _ = ioGroup.wait(timeout: .now() + 0.5)
                        continuation.resume(returning: CLIExecutionResult(
                            exitCode: 124,
                            stdout: Data(),
                            stderr: "Command timed out after \(timeout)s"
                        ))
                        return
                    }

                    _ = ioGroup.wait(timeout: .now() + 1.0)
                    let errStr = String(data: stderrBox.get(), encoding: .utf8) ?? ""
                    continuation.resume(returning: CLIExecutionResult(
                        exitCode: process.terminationStatus,
                        stdout: stdoutBox.get(),
                        stderr: errStr
                    ))
                }
            }
        } onCancel: {
            box.terminateBounded()
        }
    }
}

public final class OrcaCLIClient: Sendable {
    private let runner: OrcaCommandRunner
    private let remoteFailures = RemoteFailureTracker()
    private let offlineThreshold: Int

    public init(runner: OrcaCommandRunner = SystemOrcaRunner(), offlineThreshold: Int = 3) {
        self.runner = runner
        self.offlineThreshold = max(1, offlineThreshold)
    }

    public func fetchSnapshot(
        includeEnvironments: Set<String>? = nil,
        previous: HUDSnapshot? = nil
    ) async -> HUDSnapshot {
        let now = Date()
        let hostResult = await decode(["host", "list", "--json"], as: OrcaEnvelope<OrcaHostListResult>.self, timeout: 6)
        guard let hostList = hostResult?.result?.hosts, hostResult?.ok == true else {
            return HUDSnapshot(
                updatedAt: now,
                lastHealthyAt: previous?.lastHealthyAt,
                orcaReachable: false,
                errorMessage: "无法连接到 Orca Runtime，请确认 Orca 正在运行",
                degradedSources: ["runtime"],
                hosts: previous?.hosts.map {
                    HUDHostStatus(id: $0.id, name: $0.name, isLocal: $0.isLocal, isReachable: false, activeCount: $0.activeCount)
                } ?? [],
                needsAttention: previous?.needsAttention ?? [],
                working: previous?.working ?? [],
                idle: previous?.idle ?? []
            )
        }

        var degradedSources: [String] = []

        let targetEnvironments = hostList.filter { host in
            guard host.kind == "environment" else { return false }
            if let filter = includeEnvironments, !filter.isEmpty {
                return filter.contains(host.name)
            }
            return true
        }

        async let botEnvelope = decode(["bot", "list", "--json"], as: OrcaEnvelope<OrcaBotListResult>.self, timeout: 8)
        async let localAgentsEnvelope = decode(["agent", "list", "--json"], as: OrcaEnvelope<OrcaAgentListResult>.self, timeout: 8)
        async let workerEnvelope = decode(["orchestration", "worker-list", "--json"], as: OrcaEnvelope<OrcaWorkerListResult>.self, timeout: 8)
        async let runEnvelope = decode(["orchestration", "run-list", "--json"], as: OrcaEnvelope<OrcaRunListResult>.self, timeout: 8)

        let botsPayload = await botEnvelope
        let botsOk = botsPayload?.ok == true && botsPayload?.result != nil
        if !botsOk { degradedSources.append("bots") }

        let localAgentsPayload = await localAgentsEnvelope
        let localAgentsOk = localAgentsPayload?.ok == true && localAgentsPayload?.result != nil
        if !localAgentsOk {
            degradedSources.append("agents:local")
        } else if localAgentsPayload?.result?.truncated == true {
            degradedSources.append("agents:local(truncated)")
        }

        let workersPayload = await workerEnvelope
        let workersOk = workersPayload?.ok == true && workersPayload?.result != nil
        if !workersOk { degradedSources.append("workers") }

        let runsPayload = await runEnvelope
        let runsOk = runsPayload?.ok == true && runsPayload?.result != nil
        if !runsOk { degradedSources.append("runs") }

        // Always query all target environments directly with generous 10s timeout (don't skip based on bot list hiccups).
        let remoteAgentsResults: [(hostName: String, reachable: Bool, truncated: Bool, agents: [OrcaAgentInfo])] = await withTaskGroup(
            of: (String, Bool, Bool, [OrcaAgentInfo]).self
        ) { group in
            for env in targetEnvironments {
                group.addTask {
                    let res = await self.decode(
                        ["--environment", env.name, "agent", "list", "--json"],
                        as: OrcaEnvelope<OrcaAgentListResult>.self,
                        timeout: 10
                    )
                    if let payload = res?.result, res?.ok == true {
                        return (env.name, true, payload.truncated == true, payload.agents)
                    } else {
                        return (env.name, false, false, [])
                    }
                }
            }

            var collected: [(String, Bool, Bool, [OrcaAgentInfo])] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        // Fetch open gates, tasks, and run-scoped inbox for ALL active non-legacy runs
        let activeRuns = (runsPayload?.result?.runs ?? []).filter { $0.legacy != true }
        let runDetails: ([(String?, OrcaGateInfo)], [String: OrcaTaskInfo], [OrcaInboxMessage], [String]) = await withTaskGroup(
            of: (String, [(String?, OrcaGateInfo)], [OrcaTaskInfo], [OrcaInboxMessage], [String]).self
        ) { group in
            for run in activeRuns {
                group.addTask {
                    async let gatesRes = self.decode(
                        ["orchestration", "gate-list", "--run", run.id, "--json"],
                        as: OrcaEnvelope<OrcaGateListResult>.self,
                        timeout: 6
                    )
                    async let tasksRes = self.decode(
                        ["orchestration", "task-list", "--run", run.id, "--json"],
                        as: OrcaEnvelope<OrcaTaskListResult>.self,
                        timeout: 6
                    )
                    async let inboxRes = self.decode(
                        ["orchestration", "inbox", "--run", run.id, "--json"],
                        as: OrcaEnvelope<OrcaInboxResult>.self,
                        timeout: 6
                    )

                    var failures: [String] = []
                    let gPayload = await gatesRes
                    if gPayload?.ok != true || gPayload?.result == nil { failures.append("gates:\(run.id)") }
                    let tPayload = await tasksRes
                    if tPayload?.ok != true || tPayload?.result == nil { failures.append("tasks:\(run.id)") }
                    let iPayload = await inboxRes
                    if iPayload?.ok != true || iPayload?.result == nil { failures.append("inbox:\(run.id)") }

                    let resolvedRunId = gPayload?.result?.runId ?? run.id
                    let gatesWithRun = (gPayload?.result?.gates ?? []).map { (Optional(resolvedRunId), $0) }
                    return (
                        run.id,
                        gatesWithRun,
                        tPayload?.result?.tasks ?? [],
                        iPayload?.result?.messages ?? [],
                        failures
                    )
                }
            }

            var allGates: [(String?, OrcaGateInfo)] = []
            var taskMap: [String: OrcaTaskInfo] = [:]
            var allInbox: [OrcaInboxMessage] = []
            var failures: [String] = []

            for await (_, g, t, m, f) in group {
                allGates.append(contentsOf: g)
                for task in t { taskMap[task.id] = task }
                allInbox.append(contentsOf: m)
                failures.append(contentsOf: f)
            }
            return (allGates, taskMap, allInbox, failures)
        }
        degradedSources.append(contentsOf: runDetails.3)

        let localAgents = localAgentsPayload?.result?.agents ?? []
        let localHostName = hostList.first(where: { $0.kind == "local" })?.machineName ?? "Mac"
        let localActive = localAgents.filter { isActiveState($0.normalizedState) }.count

        var hostStatuses: [HUDHostStatus] = [
            HUDHostStatus(
                id: "local",
                name: "Mac",
                isLocal: true,
                isReachable: localAgentsOk,
                activeCount: localActive
            )
        ]

        var agentsByHost: [(hostName: String, agents: [OrcaAgentInfo])] = []
        if localAgentsOk {
            agentsByHost.append((hostName: localHostName, agents: localAgents))
        }

        // Debounce transient remote environment failures: keep last known host & tasks for up to (offlineThreshold - 1) consecutive failures.
        let prevHostsByName = Dictionary(uniqueKeysWithValues: (previous?.hosts ?? []).map { ($0.name, $0) })
        var retainedRemoteHosts = Set<String>()

        let remoteLookup = Dictionary(
            uniqueKeysWithValues: remoteAgentsResults.map { ($0.hostName, ($0.reachable, $0.truncated, $0.agents)) }
        )
        for env in targetEnvironments {
            if let (reachable, truncated, agents) = remoteLookup[env.name], reachable {
                remoteFailures.recordSuccess(host: env.name)
                if truncated { degradedSources.append("agents:\(env.name)(truncated)") }
                hostStatuses.append(HUDHostStatus(
                    id: env.id,
                    name: env.name,
                    isLocal: false,
                    isReachable: true,
                    activeCount: agents.filter { isActiveState($0.normalizedState) }.count
                ))
                agentsByHost.append((hostName: env.name, agents: agents))
            } else {
                let failCount = remoteFailures.recordFailure(host: env.name)
                if let prevHost = prevHostsByName[env.name], prevHost.isReachable, failCount < offlineThreshold {
                    // Transient hiccup: retain previous online host badge and cached items without flickering.
                    retainedRemoteHosts.insert(env.name)
                    hostStatuses.append(prevHost)
                } else {
                    hostStatuses.append(HUDHostStatus(
                        id: env.id,
                        name: env.name,
                        isLocal: false,
                        isReachable: false,
                        activeCount: 0
                    ))
                }
            }
        }

        let built = HUDSnapshotBuilder.build(
            updatedAt: now,
            lastHealthyAt: degradedSources.isEmpty ? now : previous?.lastHealthyAt,
            orcaReachable: true,
            errorMessage: degradedSources.isEmpty
                ? nil
                : "部分数据源拉取异常（\(degradedSources.prefix(3).joined(separator: ", "))），已保留缓存状态",
            degradedSources: degradedSources,
            hosts: hostStatuses,
            bots: botsPayload?.result?.bots ?? [],
            agentsByHost: agentsByHost,
            gates: runDetails.0,
            inbox: runDetails.2,
            workers: workersPayload?.result?.workers ?? [],
            tasksById: runDetails.1
        )

        if (!degradedSources.isEmpty || !retainedRemoteHosts.isEmpty), let prev = previous {
            return mergePreservingFailedKinds(
                fresh: built,
                previous: prev,
                botsFailed: !botsOk,
                localAgentsFailed: !localAgentsOk,
                localHostName: localHostName,
                retainedRemoteHosts: retainedRemoteHosts,
                workersFailed: !workersOk,
                runsOrInboxFailed: !runsOk || !runDetails.3.isEmpty
            )
        }

        return built
    }

    public func openOrca() async {
        _ = await runner.run(arguments: ["open"], timeout: 5)
    }

    public func openBotChat(botName: String, chatId: String? = nil) async {
        var resolvedChatId = chatId
        if resolvedChatId == nil {
            let chatsRes = await decode(
                ["bot", "chats", "--bot", botName, "--json"],
                as: OrcaEnvelope<OrcaBotChatsResult>.self,
                timeout: 4
            )
            let chats = chatsRes?.result?.chats ?? []
            resolvedChatId = chats.first(where: { $0.isHome == true })?.resolvedChatId
                ?? chats.first?.resolvedChatId
        }

        if let cid = resolvedChatId, !cid.isEmpty {
            let res = await runner.run(arguments: ["bot", "chats", "open", cid, "--bot", botName], timeout: 5)
            if res.exitCode == 0 { return }
        }
        await openOrca()
    }

    private func mergePreservingFailedKinds(
        fresh: HUDSnapshot,
        previous: HUDSnapshot,
        botsFailed: Bool,
        localAgentsFailed: Bool,
        localHostName: String,
        retainedRemoteHosts: Set<String>,
        workersFailed: Bool,
        runsOrInboxFailed: Bool
    ) -> HUDSnapshot {
        func shouldKeep(_ item: HUDItem) -> Bool {
            switch item.kind {
            case .bot:
                return botsFailed
            case .agent:
                if localAgentsFailed && item.hostLabel == localHostName {
                    return true
                }
                return retainedRemoteHosts.contains(item.hostLabel)
            case .worker:
                return workersFailed
            case .gate, .inbox:
                return runsOrInboxFailed
            }
        }

        func mergeBucket(_ freshItems: [HUDItem], _ prevItems: [HUDItem]) -> [HUDItem] {
            var merged = freshItems
            let existingIds = Set(merged.map(\.id))
            for item in prevItems where shouldKeep(item) && !existingIds.contains(item.id) {
                merged.append(item)
            }
            return merged
        }

        return HUDSnapshot(
            updatedAt: fresh.updatedAt,
            lastHealthyAt: fresh.lastHealthyAt ?? previous.lastHealthyAt,
            orcaReachable: fresh.orcaReachable,
            errorMessage: fresh.errorMessage,
            degradedSources: fresh.degradedSources,
            hosts: fresh.hosts,
            needsAttention: mergeBucket(fresh.needsAttention, previous.needsAttention),
            working: mergeBucket(fresh.working, previous.working),
            idle: mergeBucket(fresh.idle, previous.idle)
        )
    }

    private func decode<T: Decodable>(_ args: [String], as type: T.Type, timeout: TimeInterval) async -> T? {
        let res = await runner.run(arguments: args, timeout: timeout)
        guard res.exitCode == 0, !res.stdout.isEmpty else { return nil }
        return try? JSONDecoder().decode(type, from: res.stdout)
    }

    private func isActiveState(_ state: String) -> Bool {
        ["running", "working", "streaming", "in_progress", "waiting", "blocked", "needs_approval"].contains(state)
    }
}
