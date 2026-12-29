import SwiftUI

extension Color {
  fileprivate init(sponsorRGB: String) {
    let v = Int(sponsorRGB, radix: 16) ?? 0x888888
    self.init(
      .sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255,
      blue: Double(v & 255) / 255, opacity: 1)
  }
}
struct SponsorSettings: View {
  @AppStorage("sponsor.enabled") private var enabled = false
  @AppStorage(SponsorNodeMonitor.autoFailoverKey) private var autoFailover = true
  @ObservedObject private var monitor = SponsorNodeMonitor.shared
  @State private var rules = SponsorRules.current().padded()
  @State private var identity = ""
  @State private var result: String?
  @State private var contribution: String?
  @State private var showingAddNode = false
  @State private var newNodeURL = ""
  @State private var newNodeName = ""
  @State private var newNodeRegion = ""
  @State private var addNodeError: String?
  @Environment(\.dismiss) private var dismiss
  private static let modeNames = ["总是跳过", "跳过一次", "手动跳过", "仅显示", "禁用"]

  var body: some View {
    Form {
      Section {
        SettingToggle(title: "使用空降助手", symbol: "airplane.departure", color: .purple, isOn: $enabled)
          .settingAnchor("SponsorSettings/使用空降助手")
        if enabled {
          NavigationLink {
            DeferredPage { SponsorStatusView() }
          } label: {
            HStack {
              SettingsRowLabel(title: "节点可用性状态", symbol: "waveform.path.ecg", color: .green)
              Spacer(minLength: 8)
              if monitor.isProbingAll {
                ProgressView().controlSize(.small)
              } else {
                Text(monitor.summaryText)
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(monitor.checkedEnabledCount > 0 && monitor.operationalCount == 0 ? .red : .secondary)
              }
            }
          }
          .settingAnchor("SponsorSettings/检查连接")
          SettingToggle(title: "失败自动跳过节点", symbol: "arrow.triangle.branch", color: .blue, isOn: $autoFailover)
            .settingAnchor("SponsorSettings/失败自动跳过节点")
        }
      } footer: {
        Text("基于 BilibiliSponsorBlock 社区标注自动跳过广告与片头片尾。开启自动跳过后，首选节点超时或不可用会自动切换至下一个启用节点。")
      }

      if enabled {
        Section {
          ForEach(monitor.nodes) { node in
            let health = monitor.health[node.url]
            HStack(spacing: 10) {
              Circle()
                .fill(node.enabled ? (health?.state.color ?? Color.secondary.opacity(0.45)) : Color.secondary.opacity(0.25))
                .frame(width: 8, height: 8)
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                  Text(node.displayName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(node.enabled ? .primary : .secondary)
                    .lineLimit(1)
                  if monitor.activeServerURL == node.url {
                    Text("活跃")
                      .font(.system(size: 10, weight: .semibold))
                      .foregroundStyle(.green)
                      .padding(.horizontal, 5)
                      .padding(.vertical, 1)
                      .background(Color.green.opacity(0.14), in: Capsule())
                  }
                  if !node.region.isEmpty {
                    Text(node.region)
                      .font(.system(size: 10, weight: .medium))
                      .foregroundStyle(.secondary)
                      .padding(.horizontal, 4.5)
                      .padding(.vertical, 1)
                      .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                  }
                }
                Text(node.host)
                  .font(.caption2.monospaced())
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
              Spacer(minLength: 4)
              if let ms = health?.latencyMs, health?.state != .down {
                Text("\(ms)ms")
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(health?.state.color ?? .secondary)
              } else if health?.state == .down {
                Text("异常")
                  .font(.caption2)
                  .foregroundStyle(.red)
              }
              Toggle("", isOn: Binding(
                get: { node.enabled },
                set: { monitor.setEnabled($0, for: node.url) }
              ))
              .labelsHidden()
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
              if node.isCustom {
                Button("删除", role: .destructive) { monitor.removeNode(node.url) }
              }
              Button("置顶") {
                withAnimation(.snappy(duration: 0.25)) { monitor.promoteToTop(node.url) }
              }
              .tint(.blue)
            }
            .contextMenu {
              Button("设为首选（置顶）", systemImage: "arrow.up.to.line") {
                withAnimation(.snappy(duration: 0.25)) { monitor.promoteToTop(node.url) }
              }
              Button("立即测速", systemImage: "bolt.horizontal") {
                Task { await monitor.probeNode(node) }
              }
              Button("复制地址", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = node.url
                result = "已复制节点地址"
              }
              if node.isCustom {
                Divider()
                Button("删除自定义节点", systemImage: "trash", role: .destructive) {
                  monitor.removeNode(node.url)
                }
              }
            }
          }
          .onMove { offsets, destination in
            monitor.moveNodes(from: offsets, to: destination)
          }

          Button {
            newNodeURL = ""; newNodeName = ""; newNodeRegion = ""; addNodeError = nil
            showingAddNode = true
          } label: {
            SettingsRowLabel(title: "添加自定义节点", symbol: "plus.circle.fill", color: .blue)
          }
          .settingAnchor("SponsorSettings/服务地址")

          Button {
            TouchFeedback.light()
            Task {
              await monitor.syncOfficialCatalog()
              result = monitor.lastSyncMessage
            }
          } label: {
            HStack {
              SettingsRowLabel(title: "同步官方节点列表", symbol: "arrow.triangle.2.circlepath", color: .teal)
              Spacer()
              if monitor.isSyncingCatalog {
                ProgressView().controlSize(.small)
              } else {
                Text(monitor.catalogUpdatedAt).font(.caption).foregroundStyle(.secondary)
              }
            }
          }
          .disabled(monitor.isSyncingCatalog)

          Button {
            TouchFeedback.light()
            withAnimation(.snappy(duration: 0.25)) { monitor.sortByLatency() }
            result = "已按最近延迟重新排序节点"
          } label: {
            SettingsRowLabel(title: "按延迟自动优选排序", symbol: "arrow.up.arrow.down", color: .indigo)
          }

          Button("恢复默认节点列表") {
            withAnimation(.snappy(duration: 0.25)) { monitor.resetDefaults() }
            result = "已恢复内置官方与社区节点列表"
          }
          .settingAnchor("SponsorSettings/恢复默认地址")

          if let base = try? SponsorAPI().base, let origin = PrivateServiceOrigin(.sponsor, base) {
            NavigationLink("首选节点服务器证书") {
              DeferredPage { PrivateTrustPanel(origin: origin).id(origin) }
            }
            .settingAnchor("SponsorSettings/服务器证书")
          }
        } header: {
          HStack {
            Text("节点列表（按优先级尝试）")
            Spacer()
            EditButton().font(.caption)
          }
        } footer: {
          if let result {
            Text(result)
          } else {
            Text("内置 BilibiliSponsorBlock/server_list 官方与社区镜像节点；可拖动调整优先级，或点顶部「节点可用性状态」实时测速。")
          }
        }

        Section {
          HStack {
            SettingsRowLabel(title: "最短片段时长", symbol: "timer", color: .orange)
            Spacer(minLength: 12)
            TextField("最短自动跳过时长（秒）", value: $rules.minimum, format: .number, prompt: Text("0"))
              .settingAnchor("SponsorSettings/最短自动跳过时长（秒）").keyboardType(.decimalPad)
              .multilineTextAlignment(.trailing).monospacedDigit().frame(maxWidth: 70)
            Text("秒").foregroundStyle(.secondary)
          }
          SettingToggle(title: "显示跳过提示", symbol: "text.bubble", color: .blue, isOn: $rules.toast)
            .settingAnchor("SponsorSettings/显示跳过提示")
          SettingToggle(title: "向服务器统计跳过次数", symbol: "chart.bar", color: .teal, isOn: $rules.track)
            .settingAnchor("SponsorSettings/向服务器统计跳过次数")
          Button {
            Task {
              do {
                let r = try await SponsorAPI().stats()
                contribution = "提交 \(r.segmentCount) 段 · 使用 \(r.viewCount) 次 · 节省 \(r.minutesSaved.formatted(.number.precision(.fractionLength(0)))) 分钟"
              } catch { contribution = error.localizedDescription }
            }
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              SettingsRowLabel(title: "我的贡献", symbol: "person.crop.circle.badge.checkmark", color: .indigo)
              if let contribution {
                Text(contribution).font(.caption).foregroundStyle(.secondary).padding(.leading, 40)
              }
            }
          }.settingAnchor("SponsorSettings/我的贡献")
        } footer: {
          Text("短于此时长的片段不会被自动跳过")
        }

        Section {
          ForEach(Array(SponsorCategory.all.enumerated()), id: \.element.id) { i, c in
            let mode = rules.modes[i]
            let color = Color(sponsorRGB: rules.colors[i].isEmpty ? c.rgb : rules.colors[i])
            HStack(spacing: 12) {
              NavigationLink {
                SponsorCategoryColor(title: c.title, fallback: c.rgb, hex: $rules.colors[i])
              } label: {
                HStack(spacing: 10) {
                  Circle().fill(color).frame(width: 12, height: 12)
                    .overlay { Circle().stroke(.separator, lineWidth: 0.5) }
                  Text(c.title).foregroundStyle(mode == 4 ? .secondary : .primary)
                }
              }
              Menu {
                Picker("处理方式", selection: $rules.modes[i]) {
                  ForEach(Array(Self.modeNames.enumerated()), id: \.offset) { n, s in Text(s).tag(n) }
                }
              } label: {
                HStack(spacing: 3) {
                  Text(Self.modeNames[min(max(mode, 0), 4)])
                  Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                }
                .font(.subheadline).foregroundStyle(mode == 4 ? Color.secondary : Color.accentColor)
              }
              .fixedSize()
            }
          }
        } header: {
          Text("片段类型")
        } footer: {
          Text("点按类型可修改标记颜色")
        }
        .settingAnchor("SponsorSettings/片段行为")

        Section {
          SecureField("迁移贡献 ID", text: $identity).textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          Button("复制本机贡献 ID") {
            do {
              UIPasteboard.general.string = try SponsorIdentity.get(SponsorAPI().base)
              result = "已复制"
            } catch { result = error.localizedDescription }
          }.settingAnchor("SponsorSettings/复制本机贡献 ID")
        } header: {
          Text("用户 ID")
        } footer: {
          Text("填入其他设备的贡献 ID 后保存，可沿用原有的贡献记录")
        }

        Section {
          Link(destination: SponsorServerCatalog.repoURL) {
            VStack(alignment: .leading, spacing: 2) {
              Text("官方服务器目录 (server_list)").foregroundStyle(.primary)
              Text("github.com/BilibiliSponsorBlock/server_list").font(.caption).foregroundStyle(.secondary)
            }
          }
          Link(destination: URL(string: "https://github.com/hanydd/BilibiliSponsorBlock")!) {
            VStack(alignment: .leading, spacing: 2) {
              Text("关于空降助手").foregroundStyle(.primary)
              Text("github.com/hanydd/BilibiliSponsorBlock").font(.caption).foregroundStyle(.secondary)
            }
          }.settingAnchor("SponsorSettings/关于空降助手")
        }
      }
    }
    .navigationTitle("空降助手").navigationBarTitleDisplayMode(.inline)
    .toolbar {
      Button("保存") {
        do {
          let api = try SponsorAPI()
          try rules.validate()
          if !identity.isEmpty {
            try SponsorIdentity.set(identity, base: api.base)
            identity = ""
          }
          try rules.save()
          dismiss()
        } catch { result = error.localizedDescription }
      }
    }
    .sheet(isPresented: $showingAddNode) {
      NavigationStack {
        Form {
          Section {
            TextField("节点地址（如 https://bsb.example.com）", text: $newNodeURL)
              .keyboardType(.URL)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
            TextField("备注名称（可选）", text: $newNodeName)
            TextField("地区标签（如 CN / HK / JP，可选）", text: $newNodeRegion)
          } footer: {
            if let addNodeError {
              Text(addNodeError).foregroundStyle(.red)
            } else {
              Text("支持 HTTP 或 HTTPS 自建节点，添加后默认置顶启用。")
            }
          }
        }
        .navigationTitle("添加自定义节点")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("取消") { showingAddNode = false }
          }
          ToolbarItem(placement: .confirmationAction) {
            Button("添加") {
              do {
                try monitor.addCustomServer(rawURL: newNodeURL, name: newNodeName, region: newNodeRegion)
                let addedURL = SponsorServerNode.canonical(newNodeURL)
                showingAddNode = false
                result = "已添加节点：\(addedURL)"
                if let node = monitor.nodes.first(where: { $0.url == addedURL }) {
                  Task { await monitor.probeNode(node) }
                }
              } catch {
                addNodeError = error.localizedDescription
              }
            }
            .disabled(newNodeURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }
      }
      .presentationDetents([.medium])
    }
  }
}

/// Marker colour for one segment type: preset swatches plus a hex field.
private struct SponsorCategoryColor: View {
  let title: String, fallback: String
  @Binding var hex: String
  private static let swatches = [
    "00d400", "ffff00", "008a5c", "cc00ff", "ff1684", "00ffff", "0202ed", "008fd6", "222222",
    "7300ff", "ff9900", "e53935", "ffffff", "fb7299",
  ]
  var body: some View {
    Form {
      Section {
        HStack {
          Spacer()
          Capsule().fill(Color(sponsorRGB: hex.isEmpty ? fallback : hex)).frame(width: 180, height: 8)
          Spacer()
        }.padding(.vertical, 8)
      }
      Section("预设颜色") {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 7), spacing: 12) {
          ForEach(Self.swatches, id: \.self) { value in
            Button { hex = value == fallback ? "" : value } label: {
              Circle().fill(Color(sponsorRGB: value)).frame(width: 32, height: 32)
                .overlay { Circle().stroke(.separator, lineWidth: 0.5) }
                .overlay {
                  if (hex.isEmpty ? fallback : hex).lowercased() == value {
                    Image(systemName: "checkmark").font(.caption.weight(.bold))
                      .foregroundStyle(value == "ffffff" || value == "ffff00" ? .black : .white)
                  }
                }
            }.buttonStyle(.plain)
          }
        }.padding(.vertical, 6)
      }
      Section {
        TextField("标记颜色（十六进制）", text: $hex, prompt: Text(fallback)).textInputAutocapitalization(.never)
          .autocorrectionDisabled().font(.body.monospaced())
        if !hex.isEmpty { Button("恢复默认颜色") { hex = "" } }
      } header: {
        Text("十六进制")
      } footer: {
        Text("例如 \(fallback)，留空使用默认颜色")
      }
    }
    .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
  }
}
struct SponsorList: View {
  @ObservedObject var model: PlayerModel
  var inlineEditor = false
  @State private var authoring = false
  @State private var message: String?
  var body: some View {
    List {
      if let message {
        Label(message, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
      }
      if let error = model.sponsorError {
        Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red)
      }
      ForEach(model.sponsor) { s in
        let color = Color(sponsorRGB: model.sponsorRules.color(s))
        HStack(alignment: .top, spacing: 12) {
          RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 4)
          VStack(alignment: .leading, spacing: 6) {
            HStack {
              Text(s.detail?.title ?? s.category).font(.subheadline.weight(.semibold))
              Spacer()
              Text(clockText(s.segment[0]) + " – " + clockText(s.segment[1]))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 16) {
              Button("定位", systemImage: "scope") { model.seek(s.segment[0]) }
              if s.segment[1] > s.segment[0] {
                Button("跳过", systemImage: "forward.end") { model.skipSponsor(s) }
              }
              Spacer()
              Menu {
                Button("赞同", systemImage: "hand.thumbsup") { vote(s, 1, nil) }
                Button("不赞同", systemImage: "hand.thumbsdown") { vote(s, 0, nil) }
                Menu("建议修改类别") {
                  ForEach(SponsorCategory.all) { c in Button(c.title) { vote(s, nil, c.id) } }
                }
              } label: {
                Label("反馈", systemImage: "ellipsis.bubble")
              }
            }
            .font(.footnote).labelStyle(.titleAndIcon).buttonStyle(.borderless)
          }
        }
        .padding(.vertical, 2)
      }
    }
    .listStyle(.plain)
    .overlay {
      if model.sponsor.isEmpty && model.sponsorError == nil {
        ContentUnavailableView("暂无片段标记", systemImage: "bookmark.slash",
          description: Text("可以为这个视频添加第一条片段"))
      }
    }
    .navigationTitle("空降标记").navigationBarTitleDisplayMode(.inline).toolbar {
      Button(model.sponsorDrafts.isEmpty ? "添加片段" : "编辑草稿") {
        if model.sponsorDrafts.isEmpty { model.sponsorDrafts = [.init(end: model.seconds)] }
        authoring = true
      }.disabled(
        model.timeline.source?.bvid == nil || model.duration <= 0)
    }.piliRefreshable { await model.reloadSponsors() }
      .navigationDestination(isPresented: Binding(get: { inlineEditor && authoring }, set: { if inlineEditor { authoring = $0 } })) {
        SponsorEditor(model: model, embedded: true)
      }.piliSheet(isPresented: Binding(get: { !inlineEditor && authoring }, set: { if !inlineEditor { authoring = $0 } })) { SponsorEditor(model: model) }
  }
  private func vote(_ s: SponsorSegment, _ type: Int?, _ category: String?) {
    Task {
      do {
        try await SponsorAPI().vote(s.id, type: type, category: category)
        message = "反馈已提交"
      } catch { message = error.localizedDescription }
    }
  }
}
struct SponsorMarkers: View {
  let rows: [SponsorSegment], duration: Double, rules: SponsorRules
  var body: some View {
    Canvas { ctx, sz in
      guard duration > 0 else { return }
      for s in rows where s.valid && rules.mode(s) != 4 {
        let x = min(1, s.segment[0] / duration) * sz.width
        let end = min(1, s.segment[1] / duration) * sz.width
        ctx.fill(
          Path(CGRect(x: x, y: 0, width: max(2, end - x), height: sz.height)),
          with: .color(Color(sponsorRGB: rules.color(s))))
      }
    }.frame(height: 3).accessibilityHidden(true)
  }
}
