import Foundation

public struct CLIExecutionResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: String
}

public protocol OrcaCommandRunner: Sendable {
    func run(arguments: [String], timeout: TimeInterval) async -> CLIExecutionResult
}

public final class SystemOrcaRunner: OrcaCommandRunner, @unchecked Sendable {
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

    public func run(arguments: [String], timeout: TimeInterval = 6.0) async -> CLIExecutionResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: self.executablePath)
                process.arguments = arguments

                var env = ProcessInfo.processInfo.environment
                let extraPaths = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                env["PATH"] = extraPaths + ":" + (env["PATH"] ?? "")
                process.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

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

                let deadline = DispatchTime.now() + timeout
                let sem = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in sem.signal() }

                if sem.wait(timeout: deadline) == .timedOut {
                    process.terminate()
                    continuation.resume(returning: CLIExecutionResult(
                        exitCode: 124,
                        stdout: Data(),
                        stderr: "Command timed out after \(timeout)s"
                    ))
                    return
                }

                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let errStr = String(data: errData, encoding: .utf8) ?? ""
                continuation.resume(returning: CLIExecutionResult(
                    exitCode: process.terminationStatus,
                    stdout: outData,
                    stderr: errStr
                ))
            }
        }
    }
}

public final class OrcaCLIClient: Sendable {
    private let runner: OrcaCommandRunner
    private let decoder: JSONDecoder

    public init(runner: OrcaCommandRunner = SystemOrcaRunner()) {
        self.runner = runner
        self.decoder = JSONDecoder()
    }

    public func fetchSnapshot(includeEnvironments: Set<String>? = nil) async -> HUDSnapshot {
        let hostResult = await decode(["host", "list", "--json"], as: OrcaEnvelope<OrcaHostListResult>.self, timeout: 5)
        guard let hostList = hostResult?.result?.hosts else {
            return HUDSnapshot(
                updatedAt: Date(),
                orcaReachable: false,
                errorMessage: "无法连接到 Orca Runtime，请确认 Orca 正在运行",
                hosts: [],
                needsAttention: [],
                working: [],
                idle: []
            )
        }

        let targetEnvironments = hostList.filter { host in
            guard host.kind == "environment" else { return false }
            if let filter = includeEnvironments, !filter.isEmpty {
                return filter.contains(host.name)
            }
            return true
        }

        async let botEnvelope = decode(["bot", "list", "--json"], as: OrcaEnvelope<OrcaBotListResult>.self, timeout: 6)
        async let localAgentsEnvelope = decode(["agent", "list", "--json"], as: OrcaEnvelope<OrcaAgentListResult>.self, timeout: 6)
        async let inboxEnvelope = decode(["orchestration", "inbox", "--json"], as: OrcaEnvelope<OrcaInboxResult>.self, timeout: 6)
        async let workerEnvelope = decode(["orchestration", "worker-list", "--json"], as: OrcaEnvelope<OrcaWorkerListResult>.self, timeout: 6)
        async let runEnvelope = decode(["orchestration", "run-list", "--json"], as: OrcaEnvelope<OrcaRunListResult>.self, timeout: 6)

        let botsRes = await botEnvelope?.result
        let unreachableNames = Set((botsRes?.unreachable ?? []).map(\.name))

        // Query reachable remote environments concurrently
        let remoteAgentsResults: [(hostName: String, reachable: Bool, agents: [OrcaAgentInfo])] = await withTaskGroup(
            of: (String, Bool, [OrcaAgentInfo]).self
        ) { group in
            for env in targetEnvironments {
                if unreachableNames.contains(env.name) {
                    continue
                }
                group.addTask {
                    let res = await self.decode(
                        ["--environment", env.name, "agent", "list", "--json"],
                        as: OrcaEnvelope<OrcaAgentListResult>.self,
                        timeout: 5
                    )
                    if let agents = res?.result?.agents, res?.ok == true {
                        return (env.name, true, agents)
                    } else {
                        return (env.name, false, [])
                    }
                }
            }

            var collected: [(String, Bool, [OrcaAgentInfo])] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        // Fetch open gates and tasks for active non-legacy runs
        let activeRuns = (await runEnvelope?.result?.runs ?? []).filter { $0.legacy != true }
        let runDetails: ([OrcaGateInfo], [String: OrcaTaskInfo]) = await withTaskGroup(
            of: ([OrcaGateInfo], [OrcaTaskInfo]).self
        ) { group in
            for run in activeRuns.prefix(5) {
                group.addTask {
                    async let gatesRes = self.decode(
                        ["orchestration", "gate-list", "--run", run.id, "--json"],
                        as: OrcaEnvelope<OrcaGateListResult>.self,
                        timeout: 4
                    )
                    async let tasksRes = self.decode(
                        ["orchestration", "task-list", "--run", run.id, "--json"],
                        as: OrcaEnvelope<OrcaTaskListResult>.self,
                        timeout: 4
                    )
                    return (
                        await gatesRes?.result?.gates ?? [],
                        await tasksRes?.result?.tasks ?? []
                    )
                }
            }

            var allGates: [OrcaGateInfo] = []
            var taskMap: [String: OrcaTaskInfo] = [:]
            for await (g, t) in group {
                allGates.append(contentsOf: g)
                for task in t {
                    taskMap[task.id] = task
                }
            }
            return (allGates, taskMap)
        }

        let localAgents = await localAgentsEnvelope?.result?.agents ?? []
        let localHostName = hostList.first(where: { $0.kind == "local" })?.machineName ?? "Mac"
        let localActive = localAgents.filter { isActiveState($0.normalizedState) }.count

        var hostStatuses: [HUDHostStatus] = [
            HUDHostStatus(
                id: "local",
                name: "Mac",
                isLocal: true,
                isReachable: true,
                activeCount: localActive
            )
        ]

        var agentsByHost: [(hostName: String, agents: [OrcaAgentInfo])] = [
            (hostName: localHostName, agents: localAgents)
        ]

        let remoteLookup = Dictionary(uniqueKeysWithValues: remoteAgentsResults.map { ($0.hostName, ($0.reachable, $0.agents)) })
        for env in targetEnvironments {
            if let (reachable, agents) = remoteLookup[env.name] {
                hostStatuses.append(HUDHostStatus(
                    id: env.id,
                    name: env.name,
                    isLocal: false,
                    isReachable: reachable,
                    activeCount: agents.filter { isActiveState($0.normalizedState) }.count
                ))
                if reachable {
                    agentsByHost.append((hostName: env.name, agents: agents))
                }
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

        let inboxMessages = await inboxEnvelope?.result?.messages ?? []
        let workers = await workerEnvelope?.result?.workers ?? []

        return HUDSnapshotBuilder.build(
            updatedAt: Date(),
            orcaReachable: true,
            hosts: hostStatuses,
            bots: botsRes?.bots ?? [],
            agentsByHost: agentsByHost,
            gates: runDetails.0,
            inbox: inboxMessages,
            workers: workers,
            tasksById: runDetails.1
        )
    }

    public func openOrca() async {
        _ = await runner.run(arguments: ["open"], timeout: 5)
    }

    public func openBotChat(botName: String) async {
        _ = await runner.run(arguments: ["bot", "chats", "open", "--bot", botName], timeout: 5)
    }

    private func decode<T: Decodable>(_ args: [String], as type: T.Type, timeout: TimeInterval) async -> T? {
        let res = await runner.run(arguments: args, timeout: timeout)
        guard res.exitCode == 0, !res.stdout.isEmpty else { return nil }
        return try? decoder.decode(type, from: res.stdout)
    }

    private func isActiveState(_ state: String) -> Bool {
        ["running", "working", "streaming", "in_progress", "waiting", "blocked", "needs_approval"].contains(state)
    }
}
