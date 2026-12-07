import AppKit
import OrcaHUDCore
import SwiftUI

struct HUDPopoverView: View {
    @ObservedObject var store: HUDStore
    let height: CGFloat
    @State private var showIdleSection = false
    @State private var showSettings = false
    @State private var expandedIds: Set<String> = []

    init(store: HUDStore, height: CGFloat = 680) {
        self.store = store
        self.height = height
    }

    var body: some View {
        VStack(spacing: 0) {
            headerView
            hostStripView
            Divider().opacity(0.4)

            if showSettings {
                settingsView
            } else {
                contentListView
            }

            Divider().opacity(0.4)
            footerView
        }
        .frame(width: 420, height: height)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Header

    private var headerView: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.13, green: 0.36, blue: 0.37), Color(red: 0.09, green: 0.25, blue: 0.28)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 40, height: 40)
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Orca HUD")
                    .font(.system(size: 17, weight: .bold))
                Text(headerSubtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(headerSubtitleColor)
            }

            Spacer()

            Button {
                store.refreshNow()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .medium))
                    .rotationEffect(.degrees(store.isRefreshing ? 360 : 0))
                    .animation(store.isRefreshing ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: store.isRefreshing)
            }
            .buttonStyle(.plain)
            .help("立即刷新")

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    showSettings.toggle()
                }
            } label: {
                Image(systemName: showSettings ? "xmark.circle.fill" : "gearshape")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("设置")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var headerSubtitle: String {
        if !store.snapshot.orcaReachable {
            return "未连接到 Orca Runtime"
        }
        if store.snapshot.isDegraded {
            return "部分数据异常（已保留上次缓存）"
        }
        let att = store.snapshot.attentionCount
        let work = store.snapshot.working.count
        if att > 0 {
            return "\(att) 项待你处理 · \(work) 项运行中"
        } else if work > 0 {
            return "\(work) 项正在干活 · 无需打扰"
        } else {
            return "全部空闲 · 运转正常"
        }
    }

    private var headerSubtitleColor: Color {
        if !store.snapshot.orcaReachable || store.snapshot.isDegraded {
            return .orange
        }
        return store.snapshot.attentionCount > 0 ? .red : .secondary
    }

    // MARK: - Multi-Host Strip

    private var hostStripView: some View {
        let visibleHosts = store.snapshot.hosts.filter { store.showOfflineHosts || $0.isReachable }
        return Group {
            if !visibleHosts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(visibleHosts) { host in
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(host.isReachable ? Color.green : Color.gray.opacity(0.5))
                                    .frame(width: 6, height: 6)
                                Text(host.name)
                                    .font(.system(size: 11, weight: .medium))
                                if host.activeCount > 0 {
                                    Text("\(host.activeCount)")
                                        .font(.system(size: 10, weight: .bold))
                                        .padding(.horizontal, 4)
                                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
            }
        }
    }

    // MARK: - Main List

    private var contentListView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let err = store.snapshot.errorMessage {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(err)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                            if let lastOk = store.snapshot.lastHealthyAt {
                                Text("上次完整同步：\(formattedTime(lastOk))")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }

                // 1. Needs Attention
                if !store.snapshot.needsAttention.isEmpty {
                    sectionHeader(
                        icon: "bell.badge.fill",
                        title: "等你处理",
                        count: store.snapshot.needsAttention.count,
                        tint: .red
                    )
                    ForEach(store.snapshot.needsAttention) { item in
                        HUDCardView(
                            item: item,
                            isExpanded: expandedIds.contains(item.id),
                            onToggleExpand: { toggleExpand(item.id) },
                            onOpen: { store.openItem(item) }
                        )
                    }
                }

                // 2. Working
                if !store.snapshot.working.isEmpty {
                    sectionHeader(
                        icon: "waveform",
                        title: "正在干活",
                        count: store.snapshot.working.count,
                        tint: Color(red: 0.13, green: 0.52, blue: 0.45)
                    )
                    ForEach(store.snapshot.working) { item in
                        HUDCardView(
                            item: item,
                            isExpanded: expandedIds.contains(item.id),
                            onToggleExpand: { toggleExpand(item.id) },
                            onOpen: { store.openItem(item) }
                        )
                    }
                }

                // 3. Idle / Recent Done
                if !store.snapshot.idle.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showIdleSection.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "clock")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Text("最近完成 / 空闲")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text("\(store.snapshot.idle.count)")
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.14), in: Capsule())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName: showIdleSection ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)

                    if showIdleSection || (store.snapshot.needsAttention.isEmpty && store.snapshot.working.isEmpty) {
                        ForEach(store.snapshot.idle.prefix(12)) { item in
                            HUDCardView(
                                item: item,
                                isExpanded: false,
                                onToggleExpand: {},
                                onOpen: { store.openItem(item) }
                            )
                        }
                    }
                }

                if store.snapshot.orcaReachable
                    && !store.snapshot.isDegraded
                    && store.snapshot.needsAttention.isEmpty
                    && store.snapshot.working.isEmpty
                    && store.snapshot.idle.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 24))
                            .foregroundStyle(.secondary)
                        Text("当前没有活跃的 Bot 或 Agent")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                }
            }
            .padding(14)
        }
    }

    // MARK: - Settings

    private var settingsView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("偏好设置")
                .font(.system(size: 14, weight: .semibold))

            Toggle("出现新的「等你处理」项时发送系统通知", isOn: $store.notificationsEnabled)
                .font(.system(size: 13))

            Toggle("在顶部状态条显示离线主机", isOn: $store.showOfflineHosts)
                .font(.system(size: 13))

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("快捷键")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("⌥Space（Option + 空格）随时呼出 / 隐藏看板")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack {
                Spacer()
                Button(role: .destructive) {
                    NSApp.terminate(nil)
                } label: {
                    Label("退出 Orca HUD", systemImage: "power")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Footer

    private var footerView: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Circle()
                    .fill(store.snapshot.orcaReachable && !store.snapshot.isDegraded ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)
                Text(store.isRefreshing ? "更新中..." : "更新于 \(formattedTime(store.snapshot.updatedAt))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("⌥空格")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))

            Button {
                store.openOrca()
            } label: {
                HStack(spacing: 4) {
                    Text("打开 Orca")
                    Image(systemName: "arrow.up.right")
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color(red: 0.13, green: 0.36, blue: 0.37), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Helpers

    private func sectionHeader(icon: String, title: String, count: Int, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 13, weight: .bold))
            Text("\(count)")
                .font(.system(size: 11, weight: .bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(tint.opacity(0.14), in: Capsule())
                .foregroundStyle(tint)
            Spacer()
        }
        .padding(.top, 2)
    }

    private func toggleExpand(_ id: String) {
        if expandedIds.contains(id) {
            expandedIds.remove(id)
        } else {
            expandedIds.insert(id)
        }
    }

    private func formattedTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }
}

// MARK: - Card Component

private struct HUDCardView: View {
    let item: HUDItem
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                iconBadge

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)
                        Text(item.hostLabel)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                        Spacer(minLength: 4)
                        statusPill
                    }

                    if item.agentName != nil || item.repoName != nil || item.workspaceName != nil {
                        agentMetadataRow
                    } else {
                        Text(item.subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if let alert = item.alertMessage, !alert.isEmpty {
                        Text(alert)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color(red: 0.78, green: 0.18, blue: 0.16))
                            .lineLimit(2)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                            .padding(.top, 2)
                    }
                }
            }

            if !item.subtasks.isEmpty {
                Divider().opacity(0.35)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(item.subtasks) { sub in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(sub.isFailed ? Color.red : (sub.isRunning ? Color.green : Color.gray))
                                .frame(width: 5, height: 5)
                            Text(sub.title)
                                .font(.system(size: 11.5))
                                .lineLimit(1)
                            Spacer()
                            Text(sub.statusText)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.leading, 42)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: Color.black.opacity(0.04), radius: 2, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    item.bucket == .needsAttention ? Color.red.opacity(0.22) : Color.primary.opacity(0.06),
                    lineWidth: 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onOpen()
        }
    }

    private var agentBrandStyle: (symbol: String, color: Color) {
        let lower = (item.agentName ?? "").lowercased()
        if lower.contains("claude") {
            return ("sparkles", Color(red: 0.85, green: 0.47, blue: 0.34)) // Anthropic terracotta
        } else if lower.contains("codex") || lower.contains("openai") {
            return ("chevron.left.forwardslash.chevron.right", Color(red: 0.06, green: 0.64, blue: 0.50)) // OpenAI emerald
        } else if lower.contains("antigravity") || lower.contains("gemini") || lower == "agy" {
            return ("sparkle", Color(red: 0.36, green: 0.42, blue: 0.98)) // Indigo
        }
        return ("terminal.fill", .blue)
    }

    private var agentMetadataRow: some View {
        HStack(spacing: 6) {
            if let agent = item.agentName, !agent.isEmpty {
                let style = agentBrandStyle
                Text(agent)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(style.color)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(style.color.opacity(0.13), in: Capsule())
                    .fixedSize()
            }

            if let repo = item.repoName, !repo.isEmpty {
                HStack(spacing: 3) {
                    Image(systemName: "folder")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(repo)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.82))
                        .lineLimit(1)
                }
                .layoutPriority(1)
            }

            if let ws = item.workspaceName, !ws.isEmpty {
                HStack(spacing: 2.5) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary.opacity(0.8))
                    Text(ws)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.top, 1)
    }

    private var iconBadge: some View {
        let (symbol, color): (String, Color) = {
            switch item.kind {
            case .gate: return ("hand.raised.fill", .red)
            case .inbox: return ("tray.full.fill", .orange)
            case .bot: return ("sparkles.rectangle.stack.fill", Color(red: 0.13, green: 0.52, blue: 0.45))
            case .agent: return agentBrandStyle
            case .worker: return ("cpu.fill", .purple)
            }
        }()

        return ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(color.opacity(0.13))
                .frame(width: 32, height: 32)
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(color)
        }
    }

    private var statusPill: some View {
        let color: Color = {
            switch item.bucket {
            case .needsAttention: return .red
            case .working: return Color(red: 0.13, green: 0.52, blue: 0.45)
            case .idle: return .secondary
            }
        }()

        return Text(item.statusLabel)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
    }
}
