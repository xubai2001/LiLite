import SwiftUI

struct AgentSettingsView: View {
  @EnvironmentObject private var accounts: AccountContext
  @State private var config = AgentConfig()
  @State private var apiKey = ""
  @State private var showKey = false
  @State private var loadedScope: String?
  @State private var testing = false
  @State private var testStatus: String?
  @State private var testSucceeded: Bool?
  @State private var notice: String?
  @State private var confirmClearChats = false

  private var accountID: String? { accounts.state.active }
  private var scopeKey: String { (accountID?.isEmpty == false) ? accountID! : "guest" }

  var body: some View {
    Form {
      Section {
        Picker(selection: Binding(
          get: { config.provider },
          set: { next in
            saveCurrentKeySilently()
            config.switchProvider(to: next)
            config.save(for: accountID)
            apiKey = AgentSecrets.apiKey(for: accountID, provider: next)
            testStatus = nil
            testSucceeded = nil
          }
        )) {
          ForEach(AgentProvider.allCases) { item in
            Text(item.title).tag(item)
          }
        } label: {
          SettingsRowLabel(title: "模型服务商", symbol: "cpu", color: .indigo)
        }

        VStack(alignment: .leading, spacing: 6) {
          Text("API 接口地址").font(.caption).foregroundStyle(.secondary)
          TextField(
            config.provider.defaultBaseURL.isEmpty ? "https://your-relay.example/v1" : config.provider.defaultBaseURL,
            text: $config.baseURL
          )
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .keyboardType(.URL)
          .font(.subheadline.monospaced())
        }

        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text("API Key（存本机钥匙串）").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(showKey ? "隐藏" : "显示") { showKey.toggle() }
              .font(.caption).buttonStyle(.borderless)
          }
          Group {
            if showKey {
              TextField("sk-...", text: $apiKey)
            } else {
              SecureField("sk-...", text: $apiKey)
            }
          }
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .font(.subheadline.monospaced())
        }

        VStack(alignment: .leading, spacing: 6) {
          Text("主模型名称").font(.caption).foregroundStyle(.secondary)
          TextField(
            config.provider.defaultModel.isEmpty ? "如 gpt-4.1-mini / deepseek-chat" : config.provider.defaultModel,
            text: $config.model
          )
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .font(.subheadline.monospaced())
          if !config.provider.suggestedModels.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 6) {
                ForEach(config.provider.suggestedModels, id: \.self) { candidate in
                  let selected = config.effectiveModel == candidate
                  Button {
                    TouchFeedback.light()
                    config.model = candidate
                  } label: {
                    Text(candidate)
                      .font(.caption.monospaced())
                      .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                      .padding(.horizontal, 10).padding(.vertical, 5)
                      .background(
                        selected ? Color.accentColor.opacity(0.14) : Color(uiColor: .tertiarySystemFill),
                        in: Capsule())
                  }.buttonStyle(.plain)
                }
              }
            }
            .padding(.top, 2)
          }
        }

        Button {
          saveAll()
          Task { await runTest() }
        } label: {
          HStack {
            SettingsRowLabel(title: testing ? "正在测试连接…" : "保存并测试连接", symbol: "bolt.horizontal.circle.fill", color: .green)
            Spacer()
            if testing {
              ProgressView()
            } else if let ok = testSucceeded {
              Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? Color.green : Color.orange)
            }
          }
        }
        .disabled(testing)
      } header: {
        Text("模型与密钥")
      } footer: {
        VStack(alignment: .leading, spacing: 4) {
          if let testStatus {
            Text(testStatus).foregroundStyle(testSucceeded == true ? Color.green : Color.red)
          }
          Text("API Key 仅保存在当前设备的系统钥匙串中，不会上传到任何第三方服务器。按账号独立保存，未单独配置时复用默认密钥。")
        }
      }

      Section {
        Picker(selection: $config.permissionMode) {
          ForEach(AgentPermissionMode.allCases) { mode in
            Text(mode.title).tag(mode)
          }
        } label: {
          SettingsRowLabel(title: "写入操作权限", symbol: "hand.raised.fill", color: .orange)
        }
        Stepper(value: $config.maxToolRounds, in: 2...16) {
          HStack {
            SettingsRowLabel(title: "最大工具调用轮次", symbol: "arrow.triangle.2.circlepath", color: .blue)
            Spacer()
            Text("\(config.maxToolRounds) 轮").foregroundStyle(.secondary).monospacedDigit()
          }
        }
        Toggle(isOn: $config.enableVision) {
          SettingsRowLabel(title: "允许附带视频画面截帧", symbol: "eye.fill", color: .purple)
        }
        if config.provider.usesAnthropicProtocol {
          Toggle(isOn: $config.enablePromptCache) {
            SettingsRowLabel(title: "启用 Prompt Caching", symbol: "memorychip", color: .teal)
          }
        }
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Text("采样温度（Temperature）").font(.subheadline)
            Spacer()
            Text(String(format: "%.2f", config.temperature)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
          }
          Slider(value: $config.temperature, in: 0...1.5, step: 0.05)
        }
      } header: {
        Text("Agent 行为与安全")
      } footer: {
        Text(config.permissionMode.summary)
      }

      Section {
        TextField("例如：叫我小李；回答尽量简短；默认帮我找时间点", text: $config.systemPersona, axis: .vertical)
          .lineLimit(3...6)
      } header: {
        Text("个性化称呼与偏好")
      } footer: {
        Text("会附加在系统提示词中，影响助手的称呼、风格与默认回答方式。")
      }

      Section("会话数据") {
        Button(role: .destructive) {
          confirmClearChats = true
        } label: {
          SettingsRowLabel(title: "清空当前账号全部 Agent 对话", symbol: "trash.fill", color: .red)
        }
        Button(role: .destructive) {
          apiKey = ""
          do {
            try AgentSecrets.save("", for: accountID, provider: config.provider)
            notice = "已移除当前服务商 API Key"
            testStatus = nil
            testSucceeded = nil
          } catch {
            notice = error.localizedDescription
          }
        } label: {
          SettingsRowLabel(title: "删除当前服务商 API Key", symbol: "key.slash.fill", color: .red)
        }
      }
      if let notice {
        Section { Text(notice).font(.footnote).foregroundStyle(.secondary) }
      }
    }
    .piliCompactSettingsList()
    .navigationTitle("AI Agent 设置")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear { loadIfNeeded() }
    .onChange(of: scopeKey) { _, _ in loadIfNeeded(force: true) }
    .onChange(of: config) { _, next in
      if loadedScope == scopeKey { next.save(for: accountID) }
    }
    .onDisappear { saveAll() }
    .confirmationDialog("清空全部 Agent 对话？", isPresented: $confirmClearChats, titleVisibility: .visible) {
      Button("清空", role: .destructive) {
        AgentSessionStore.shared.clearAll(for: accountID)
        notice = "已清空当前账号的 Agent 对话记录"
      }
    }
  }

  private func loadIfNeeded(force: Bool = false) {
    guard force || loadedScope != scopeKey else { return }
    loadedScope = scopeKey
    config = AgentConfig.load(for: accountID)
    apiKey = AgentSecrets.apiKey(for: accountID, provider: config.provider)
  }

  private func saveCurrentKeySilently() {
    try? AgentSecrets.save(apiKey, for: accountID, provider: config.provider)
  }

  private func saveAll() {
    config.save(for: accountID)
    do {
      try AgentSecrets.save(apiKey, for: accountID, provider: config.provider)
    } catch {
      notice = error.localizedDescription
    }
  }

  @MainActor private func runTest() async {
    testing = true
    testStatus = nil
    testSucceeded = nil
    defer { testing = false }
    do {
      let result = try await AgentLLMClient.shared.testConnection(config: config, apiKey: apiKey)
      testStatus = result
      testSucceeded = true
    } catch {
      testStatus = error.localizedDescription
      testSucceeded = false
    }
  }
}
