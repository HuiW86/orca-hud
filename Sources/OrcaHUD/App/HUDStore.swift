import Foundation
import OrcaHUDCore
import UserNotifications

@MainActor
final class HUDStore: ObservableObject {
    @Published private(set) var snapshot: HUDSnapshot = .empty
    @Published private(set) var isRefreshing: Bool = false
    @Published var isPopoverOpen: Bool = false {
        didSet { restartPollingLoop() }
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
    }

    func refreshNow() {
        Task { await performFetch() }
    }

    func openOrca() {
        Task { await client.openOrca() }
    }

    func openItem(_ item: HUDItem) {
        Task {
            if let botName = item.botNameForOpen {
                await client.openBotChat(botName: botName)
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
                let intervalNs: UInt64 = self.isPopoverOpen ? 2_500_000_000 : 6_000_000_000
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
    }

    private func performFetch() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let next = await client.fetchSnapshot()
        let currentAttentionIds = Set(next.needsAttention.map(\.id))

        if hasCompletedInitialFetch && notificationsEnabled {
            let newlyAdded = next.needsAttention.filter { !previousAttentionIds.contains($0.id) }
            if let first = newlyAdded.first {
                postNotification(
                    title: "Orca HUD · \(first.title)",
                    body: first.alertMessage ?? first.subtitle
                )
            }
        }

        previousAttentionIds = currentAttentionIds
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
