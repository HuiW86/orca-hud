import Foundation
import OrcaHUDCore
import UserNotifications

@MainActor
final class HUDStore: ObservableObject {
    @Published private(set) var snapshot: HUDSnapshot = .empty
    @Published private(set) var isRefreshing: Bool = false
    @Published var isPopoverOpen: Bool = false {
        didSet {
            guard oldValue != isPopoverOpen else { return }
            restartPollingLoop()
        }
    }
    @Published var notificationsEnabled: Bool {
        didSet { UserDefaults.standard.set(notificationsEnabled, forKey: "notificationsEnabled") }
    }
    @Published var showOfflineHosts: Bool {
        didSet { UserDefaults.standard.set(showOfflineHosts, forKey: "showOfflineHosts") }
    }

    var onSnapshotUpdated: ((HUDSnapshot) -> Void)?

    private let client: OrcaCLIClient
    private var pollTask: Task<Void, Never>?
    private var activeFetchTask: Task<Void, Never>?
    private var fetchSequence: UInt64 = 0
    private var previousAttentionIds: Set<String> = []
    private var hasCompletedInitialFetch = false

    init(client: OrcaCLIClient = OrcaCLIClient()) {
        self.client = client
        self.notificationsEnabled = UserDefaults.standard.object(forKey: "notificationsEnabled") as? Bool ?? true
        self.showOfflineHosts = UserDefaults.standard.object(forKey: "showOfflineHosts") as? Bool ?? false
        requestNotificationPermissionIfBundled()
    }

    func start() {
        restartPollingLoop()
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        activeFetchTask?.cancel()
        activeFetchTask = nil
        isRefreshing = false
    }

    func refreshNow() {
        activeFetchTask?.cancel()
        activeFetchTask = Task { [weak self] in
            await self?.performFetch()
        }
    }

    func openOrca() {
        Task { await client.openOrca() }
    }

    func openItem(_ item: HUDItem) {
        Task {
            if let botName = item.botNameForOpen {
                await client.openBotChat(botName: botName, chatId: item.botChatIdForOpen)
            } else {
                await client.openOrca()
            }
        }
    }

    private func restartPollingLoop() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.performFetch()
                let intervalNs: UInt64 = self.isPopoverOpen ? 4_000_000_000 : 8_000_000_000
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
    }

    private func performFetch() async {
        fetchSequence &+= 1
        let mySeq = fetchSequence
        isRefreshing = true
        defer {
            if mySeq == fetchSequence {
                isRefreshing = false
            }
        }

        let prev = hasCompletedInitialFetch ? snapshot : nil
        let next = await client.fetchSnapshot(previous: prev)

        // Drop stale or cancelled fetch results so older responses never overwrite newer state.
        guard !Task.isCancelled, mySeq == fetchSequence else { return }

        let currentAttentionIds = Set(next.needsAttention.map(\.id))

        if hasCompletedInitialFetch && notificationsEnabled && next.orcaReachable {
            let newlyAdded = next.needsAttention.filter { !previousAttentionIds.contains($0.id) }
            if let first = newlyAdded.first {
                postNotification(
                    title: "Orca HUD · \(first.title)",
                    body: first.alertMessage ?? first.subtitle
                )
            }
        }

        // Only replace notification baseline on healthy fetches; on degraded/offline fetches keep prior IDs
        // so recovered items don't trigger duplicate notifications.
        if next.orcaReachable && !next.isDegraded {
            previousAttentionIds = currentAttentionIds
        } else {
            previousAttentionIds.formUnion(currentAttentionIds)
        }

        hasCompletedInitialFetch = true
        snapshot = next
        onSnapshotUpdated?(next)
    }

    private func requestNotificationPermissionIfBundled() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func postNotification(title: String, body: String) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}
