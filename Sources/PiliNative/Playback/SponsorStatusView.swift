import SwiftUI

/// Statuspage-inspired live availability monitor for all configured SponsorBlock endpoints.
struct SponsorStatusView: View {
  @ObservedObject private var monitor = SponsorNodeMonitor.shared
  @State private var filter: Filter = .all
  @State private var showingAddSheet = false
  @State private var newURL = ""
  @State private var newName = ""
  @State private var newRegion = ""
  @State private var addError: String?

  private enum Filter: String, CaseIterable, Identifiable {
    case all = "全部"
    case enabled = "已启用"
    case operational = "可用"
    case down = "异常"
    var id: Self { self }
  }

  private var filteredNodes: [SponsorServerNode] {
    monitor.nodes.filter { node in
      let state = monitor.health[node.url]?.state ?? .unknown
      switch filter {
      case .all: return true
      case .enabled: return node.enabled
      case .operational: return state == .operational || state == .degraded
      case .down: return state == .down
      }
    }
  }

  private var overallState: (title: String, subtitle: String, color: Color, symbol: String) {
    let enabled = monitor.enabledNodes
    guard !enabled.isEmpty else {
      return ("未启用任何节点", "请在下方启用至少一个节点以使用空降助手", .secondary, "minus.circle.fill")
    }
    let checked = monitor.checkedEnabledCount
    guard checked > 0 else {
      return ("待检测节点状态", "点击右上角刷新按钮对全部 \(monitor.nodes.count) 个节点测速", .blue, "waveform.path.ecg")
    }
    let ok = monitor.operationalCount
    if ok == enabled.count {
      let avgText = monitor.averageEnabledLatencyMs.map { "平均延迟 \($0) ms" } ?? "全部响应正常"
      return ("所有启用节点正常", "\(ok)/\(enabled.count) 个启用节点可用 · \(avgText)", .green, "checkmark.seal.fill")
    }
    if ok > 0 {
      let avgText = monitor.averageEnabledLatencyMs.map { " · 平均 \($0) ms" } ?? ""
      return ("部分节点异常", "\(ok)/\(enabled.count) 个启用节点可用\(avgText)，异常节点会自动跳过", .orange, "exclamationmark.triangle.fill")
    }
    return ("启用节点全部不可用", "请检查网络连接、切换其他镜像或同步最新节点列表", .red, "xmark.octagon.fill")
  }

  var body: some View {
    List {
      // Overall Status Hero Banner
      Section {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 12) {
            ZStack {
              Circle()
                .fill(overallState.color.opacity(0.16))
                .frame(width: 42, height: 42)
              Image(systemName: overallState.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(overallState.color)
            }
            VStack(alignment: .leading, spacing: 3) {
              Text(overallState.title)
                .font(.headline)
              Text(overallState.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
          }

          if let active = monitor.activeServerURL,
             let node = monitor.nodes.first(where: { $0.url == active }) {
            HStack(spacing: 6) {
              Circle().fill(.green).frame(width: 7, height: 7)
              Text("当前活跃节点：\(node.displayName)")
                .font(.caption.weight(.medium))
              Spacer()
              Text(node.host)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          }

          HStack(spacing: 8) {
            Button {
              TouchFeedback.light()
              Task { await monitor.probeAllNodes() }
            } label: {
              HStack(spacing: 5) {
                if monitor.isProbingAll {
                  ProgressView().controlSize(.mini)
                } else {
                  Image(systemName: "bolt.horizontal.fill")
                }
                Text(monitor.isProbingAll ? "检测中…" : "全部测速")
              }
              .font(.caption.weight(.semibold))
              .frame(maxWidth: .infinity)
              .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .disabled(monitor.isProbingAll)

            Button {
              TouchFeedback.light()
              Task { await monitor.syncOfficialCatalog() }
            } label: {
              HStack(spacing: 5) {
                if monitor.isSyncingCatalog {
                  ProgressView().controlSize(.mini)
                } else {
                  Image(systemName: "arrow.triangle.2.circlepath")
                }
                Text("同步列表")
              }
              .font(.caption.weight(.semibold))
              .frame(maxWidth: .infinity)
              .padding(.vertical, 8)
            }
            .buttonStyle(.bordered)
            .disabled(monitor.isSyncingCatalog)

            Button {
              TouchFeedback.light()
              withAnimation(.snappy(duration: 0.25)) {
                monitor.sortByLatency()
              }
            } label: {
              HStack(spacing: 4) {
                Image(systemName: "arrow.up.arrow.down")
                Text("优选排序")
              }
              .font(.caption.weight(.semibold))
              .frame(maxWidth: .infinity)
              .padding(.vertical, 8)
            }
            .buttonStyle(.bordered)
          }

          HStack {
            Text("目录日期：\(monitor.catalogUpdatedAt)")
            Spacer()
            if let checked = monitor.lastCheckedAt {
              Text("更新于 \(checked, style: .relative)前")
            } else {
              Text("共 \(monitor.nodes.count) 个节点")
            }
          }
          .font(.caption2)
          .foregroundStyle(.secondary)

          if let msg = monitor.lastSyncMessage {
            Text(msg)
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
        }
        .padding(.vertical, 4)
      }

      // Filter Picker
      Section {
        Picker("筛选", selection: $filter) {
          ForEach(Filter.allCases) { item in
            Text(item.rawValue).tag(item)
          }
        }
        .pickerStyle(.segmented)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
      }

      // Per-Node Status Cards
      Section {
        if filteredNodes.isEmpty {
          Text("当前筛选条件下暂无节点")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 12)
        } else {
          ForEach(filteredNodes) { node in
            SponsorNodeStatusCard(
              node: node,
              health: monitor.health[node.url] ?? SponsorNodeHealth(),
              isActive: monitor.activeServerURL == node.url,
              isChecking: monitor.checkingURLs.contains(node.url),
              onProbe: { Task { await monitor.probeNode(node) } },
              onToggleEnabled: { monitor.setEnabled(!node.enabled, for: node.url) },
              onPromote: {
                withAnimation(.snappy(duration: 0.25)) { monitor.promoteToTop(node.url) }
              },
              onDelete: node.isCustom ? { monitor.removeNode(node.url) } : nil
            )
          }
        }
      } header: {
        HStack {
          Text("节点可用性（近 24 次探测）")
          Spacer()
          HStack(spacing: 8) {
            legendDot(.green, "正常")
            legendDot(.orange, "较慢")
            legendDot(.red, "异常")
          }
          .font(.caption2)
          .textCase(nil)
        }
      } footer: {
        Text("单条柱状图从左到右代表历史探测记录，点击任意节点右侧测速按钮可单独检测，长按可置顶或切换启用状态。")
      }

      Section {
        Link(destination: SponsorServerCatalog.repoURL) {
          HStack {
            SettingsRowLabel(title: "官方节点目录仓库", symbol: "globe", color: .indigo)
            Spacer()
            Text("server_list")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
      } footer: {
        Text("数据来源：github.com/BilibiliSponsorBlock/server_list")
      }
    }
    .navigationTitle("空降节点状态")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItemGroup(placement: .topBarTrailing) {
        Button {
          newURL = ""; newName = ""; newRegion = ""; addError = nil
          showingAddSheet = true
        } label: {
          Image(systemName: "plus")
        }
        .accessibilityLabel("添加自定义节点")

        Button {
          TouchFeedback.light()
          Task { await monitor.probeAllNodes() }
        } label: {
          if monitor.isProbingAll {
            ProgressView().controlSize(.small)
          } else {
            Image(systemName: "arrow.clockwise")
          }
        }
        .disabled(monitor.isProbingAll)
        .accessibilityLabel("刷新全部节点状态")
      }
    }
    .task {
      if monitor.checkedEnabledCount == 0 && !monitor.isProbingAll {
        await monitor.probeAllNodes()
      }
    }
    .sheet(isPresented: $showingAddSheet) {
      NavigationStack {
        Form {
          Section {
            TextField("节点地址（如 https://bsb.example.com）", text: $newURL)
              .keyboardType(.URL)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
            TextField("备注名称（可选）", text: $newName)
            TextField("地区标签（如 CN / HK / JP，可选）", text: $newRegion)
          } footer: {
            if let addError {
              Text(addError).foregroundStyle(.red)
            } else {
              Text("自定义节点将默认置顶并启用，支持失败自动回退到其余节点。")
            }
          }
        }
        .navigationTitle("添加空降节点")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("取消") { showingAddSheet = false }
          }
          ToolbarItem(placement: .confirmationAction) {
            Button("添加") {
              do {
                try monitor.addCustomServer(rawURL: newURL, name: newName, region: newRegion)
                let addedURL = SponsorServerNode.canonical(newURL)
                showingAddSheet = false
                if let node = monitor.nodes.first(where: { $0.url == addedURL }) {
                  Task { await monitor.probeNode(node) }
                }
              } catch {
                addError = error.localizedDescription
              }
            }
            .disabled(newURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }
      }
      .presentationDetents([.medium])
    }
  }

  private func legendDot(_ color: Color, _ label: String) -> some View {
    HStack(spacing: 3) {
      Circle().fill(color).frame(width: 6, height: 6)
      Text(label).foregroundStyle(.secondary)
    }
  }
}

private struct SponsorNodeStatusCard: View {
  let node: SponsorServerNode
  let health: SponsorNodeHealth
  let isActive: Bool
  let isChecking: Bool
  let onProbe: () -> Void
  let onToggleEnabled: () -> Void
  let onPromote: () -> Void
  let onDelete: (() -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      // Header row: status dot, name, active tag, latency badge, single probe button
      HStack(alignment: .center, spacing: 8) {
        Circle()
          .fill(node.enabled ? health.state.color : Color.secondary.opacity(0.4))
          .frame(width: 9, height: 9)

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(node.displayName)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(node.enabled ? .primary : .secondary)
              .lineLimit(1)
            if isActive {
              Text("使用中")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.green)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Color.green.opacity(0.14), in: Capsule())
            }
            if !node.enabled {
              Text("已停用")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Color.secondary.opacity(0.14), in: Capsule())
            }
          }
          Text(node.host)
            .font(.caption2.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }

        Spacer(minLength: 4)

        if isChecking {
          ProgressView().controlSize(.small)
        } else {
          Button(action: onProbe) {
            latencyBadge
          }
          .buttonStyle(.plain)
        }
      }

      // Metadata tags (role, region, ipStack, mode)
      HStack(spacing: 5) {
        tagPill(node.roleBadge, tint: node.role == "primary" ? .purple : (node.isCustom ? .blue : .secondary))
        if !node.region.isEmpty { tagPill(node.region, tint: .teal) }
        if !node.ipStackLabel.isEmpty { tagPill(node.ipStackLabel, tint: .indigo) }
        if !node.modeLabel.isEmpty { tagPill(node.modeLabel, tint: .orange) }
        Spacer(minLength: 0)
        if let uptime = health.uptimePercent {
          Text(String(format: "%.0f%% 可用", uptime))
            .font(.caption2.monospacedDigit().weight(.medium))
            .foregroundStyle(uptime >= 90 ? .green : (uptime >= 50 ? .orange : .red))
        }
      }

      // 24-Bar Statuspage Uptime History Strip
      uptimeStrip

      // Bottom detail line
      HStack(spacing: 6) {
        if let err = health.lastError, !err.isEmpty {
          Text(err)
            .foregroundStyle(.red)
            .lineLimit(1)
        } else if let caps = health.capabilitiesSummary, !caps.isEmpty {
          Text(caps)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else if let detail = health.latest?.detail {
          Text(detail)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else {
          Text("点击右侧测速以检测可用性")
            .foregroundStyle(.tertiary)
        }
        Spacer(minLength: 4)
        if let avg = health.averageLatencyMs {
          Text("均 \(avg)ms")
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
      }
      .font(.caption2)
    }
    .padding(.vertical, 4)
    .opacity(node.enabled ? 1 : 0.65)
    .contextMenu {
      Button("立即测速", systemImage: "bolt.horizontal") { onProbe() }
      Button("设为首选（置顶）", systemImage: "arrow.up.to.line") { onPromote() }
      Button(node.enabled ? "停用该节点" : "启用该节点", systemImage: node.enabled ? "pause.circle" : "play.circle") {
        onToggleEnabled()
      }
      Button("复制地址", systemImage: "doc.on.doc") {
        UIPasteboard.general.string = node.url
      }
      if let onDelete {
        Divider()
        Button("删除自定义节点", systemImage: "trash", role: .destructive) { onDelete() }
      }
    }
  }

  private var latencyBadge: some View {
    Group {
      if let ms = health.latencyMs, health.state != .down {
        Text("\(ms) ms")
          .font(.caption.monospacedDigit().weight(.semibold))
          .foregroundStyle(health.state.color)
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(health.state.color.opacity(0.14), in: Capsule())
      } else {
        Text(health.state.title)
          .font(.caption.weight(.semibold))
          .foregroundStyle(health.state.color)
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(health.state.color.opacity(0.14), in: Capsule())
      }
    }
  }

  private var uptimeStrip: some View {
    let totalBars = SponsorNodeHealth.maxSamples
    let padCount = max(0, totalBars - health.samples.count)
    return HStack(spacing: 2.5) {
      ForEach(0..<totalBars, id: \.self) { index in
        let barColor: Color = {
          if index < padCount {
            return Color.secondary.opacity(0.16)
          }
          let sample = health.samples[index - padCount]
          return sample.state.color.opacity(0.9)
        }()
        RoundedRectangle(cornerRadius: 2, style: .continuous)
          .fill(barColor)
          .frame(maxWidth: .infinity)
          .frame(height: 16)
      }
    }
    .accessibilityHidden(true)
  }

  private func tagPill(_ text: String, tint: Color) -> some View {
    Text(text)
      .font(.system(size: 10, weight: .medium))
      .foregroundStyle(tint)
      .padding(.horizontal, 5.5)
      .padding(.vertical, 2)
      .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
  }
}
