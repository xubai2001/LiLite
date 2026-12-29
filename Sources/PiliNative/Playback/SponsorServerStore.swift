import Foundation
import SwiftUI

/// One SponsorBlock server endpoint sourced from `BilibiliSponsorBlock/server_list` or added by the user.
struct SponsorServerNode: Identifiable, Codable, Hashable, Sendable {
  var id: String { url }
  var url: String
  var owner: String
  var upstreamUrl: String
  var role: String
  var region: String
  var mode: String
  var ipStack: String
  var providerName: String
  var providerURL: String
  var enabled: Bool
  var isCustom: Bool

  init(
    url: String,
    owner: String = "",
    upstreamUrl: String = "",
    role: String = "mirror",
    region: String = "",
    mode: String = "",
    ipStack: String = "",
    providerName: String = "",
    providerURL: String = "",
    enabled: Bool = true,
    isCustom: Bool = false
  ) {
    self.url = Self.canonical(url)
    self.owner = owner
    self.upstreamUrl = upstreamUrl.isEmpty ? "" : Self.canonical(upstreamUrl)
    self.role = role
    self.region = region
    self.mode = mode
    self.ipStack = ipStack
    self.providerName = providerName
    self.providerURL = providerURL
    self.enabled = enabled
    self.isCustom = isCustom
  }

  static func canonical(_ raw: String) -> String {
    var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while trimmed.hasSuffix("/") { trimmed.removeLast() }
    return trimmed
  }

  var host: String {
    URL(string: url)?.host ?? url
  }

  var displayName: String {
    if !providerName.isEmpty { return providerName }
    if !owner.isEmpty { return owner }
    return host
  }

  var roleBadge: String {
    if isCustom { return "自定义" }
    return role == "primary" ? "官方主节点" : "社区镜像"
  }

  var modeLabel: String {
    switch mode {
    case "read-write": return "读写"
    case "upstream-first": return "上游优先"
    case "read-only": return "只读"
    default: return ""
    }
  }

  var ipStackLabel: String {
    switch ipStack {
    case "All": return "双栈"
    case "IPv4": return "IPv4"
    case "IPv6": return "IPv6"
    default: return ""
    }
  }

  var supportsWrite: Bool {
    mode != "read-only"
  }
}

enum SponsorProbeState: String, Codable, Sendable {
  case operational
  case degraded
  case down
  case unknown

  var title: String {
    switch self {
    case .operational: return "正常"
    case .degraded: return "较慢"
    case .down: return "异常"
    case .unknown: return "未检测"
    }
  }

  var color: Color {
    switch self {
    case .operational: return .green
    case .degraded: return .orange
    case .down: return .red
    case .unknown: return .secondary
    }
  }
}

struct SponsorProbeSample: Codable, Hashable, Sendable {
  let timestamp: Date
  let state: SponsorProbeState
  let latencyMs: Int?
  let httpStatus: Int?
  let detail: String?
}

struct SponsorNodeHealth: Codable, Hashable, Sendable {
  var samples: [SponsorProbeSample] = []
  var capabilitiesSummary: String?
  var lastError: String?

  static let maxSamples = 24

  var latest: SponsorProbeSample? { samples.last }
  var state: SponsorProbeState { latest?.state ?? .unknown }
  var latencyMs: Int? { latest?.latencyMs }

  var uptimePercent: Double? {
    guard !samples.isEmpty else { return nil }
    let ok = samples.filter { $0.state == .operational || $0.state == .degraded }.count
    return Double(ok) / Double(samples.count) * 100.0
  }

  var averageLatencyMs: Int? {
    let valid = samples.compactMap { ($0.state == .operational || $0.state == .degraded) ? $0.latencyMs : nil }
    guard !valid.isEmpty else { return nil }
    return valid.reduce(0, +) / valid.count
  }

  mutating func append(_ sample: SponsorProbeSample, capabilities: String? = nil) {
    samples.append(sample)
    if samples.count > Self.maxSamples {
      samples.removeFirst(samples.count - Self.maxSamples)
    }
    if let capabilities, !capabilities.isEmpty {
      capabilitiesSummary = capabilities
    }
    lastError = sample.state == .down ? sample.detail : nil
  }
}

/// Built-in snapshot and live updater for `https://github.com/BilibiliSponsorBlock/server_list`.
enum SponsorServerCatalog {
  static let repoURL = URL(string: "https://github.com/BilibiliSponsorBlock/server_list")!
  static let builtInUpdatedAt = "2026-12-27"
  static let remoteSources: [URL] = [
    URL(string: "https://cdn.jsdelivr.net/gh/BilibiliSponsorBlock/server_list@main/data/servers.json")!,
    URL(string: "https://fastly.jsdelivr.net/gh/BilibiliSponsorBlock/server_list@main/data/servers.json")!,
    URL(string: "https://raw.githubusercontent.com/BilibiliSponsorBlock/server_list/main/data/servers.json")!,
  ]

  static let builtIn: [SponsorServerNode] = [
    SponsorServerNode(
      url: "https://bsb.prts.cc", owner: "BilibiliSponsorBlock", upstreamUrl: "",
      role: "primary", region: "SG", mode: "read-write", ipStack: "All",
      providerName: "Re:BilibiliSponsorBlock", providerURL: "https://t.me/ReBiliSponsorBlock"),
    SponsorServerNode(
      url: "https://bsb.mugendaimewtype.com", owner: "BilibiliSponsorBlock", upstreamUrl: "",
      role: "primary", region: "Cloudflare", mode: "read-write", ipStack: "All",
      providerName: "Re:BilibiliSponsorBlock (CF)", providerURL: "https://t.me/ReBiliSponsorBlock"),
    SponsorServerNode(
      url: "https://120-25-171-215.sslip.io", owner: "RAINighty", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "CN-GZ", mode: "upstream-first", ipStack: "IPv4",
      providerName: "RAINighty"),
    SponsorServerNode(
      url: "https://bsb.958008.xyz", owner: "nord-mirror-node", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "Cloudflare", mode: "read-write", ipStack: "All",
      providerName: "nord-mirror-node"),
    SponsorServerNode(
      url: "https://bsb.nekoha149.dpdns.org", owner: "Nekoha149", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "HK", mode: "read-write", ipStack: "IPv4",
      providerName: "Nekoha149 (HK)"),
    SponsorServerNode(
      url: "https://bsb.9612306.xyz", owner: "lanyi233", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "Cloudflare", mode: "upstream-first", ipStack: "All",
      providerName: "lanyi233 (CF)"),
    SponsorServerNode(
      url: "https://eo.bsb.9612306.xyz", owner: "lanyi233", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "EdgeOne", mode: "upstream-first", ipStack: "All",
      providerName: "lanyi233 (EdgeOne)"),
    SponsorServerNode(
      url: "https://bili.vps-hz2-ali.wzjer.com", owner: "JCdomt", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "CN", mode: "upstream-first", ipStack: "IPv4",
      providerName: "JCdomt", providerURL: "https://bili.vps-hz2-ali.wzjer.com"),
    SponsorServerNode(
      url: "https://bsb.0doo.dev", owner: "ekishion", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "HK", mode: "upstream-first", ipStack: "IPv4",
      providerName: "ekishion", providerURL: "https://eki.ink"),
    SponsorServerNode(
      url: "https://bsbvc.nekoha149.dpdns.org", owner: "Nekoha149", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "Vercel", mode: "read-write", ipStack: "IPv4",
      providerName: "Nekoha149 (Vercel)"),
    SponsorServerNode(
      url: "https://bsb.konfan.cn", owner: "Summer-Tail", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "CN", mode: "upstream-first", ipStack: "All",
      providerName: "Summer-Tail", providerURL: "https://github.com/Summer-Tail"),
    SponsorServerNode(
      url: "https://bsb.zengjt.com", owner: "1molCu", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "CN", mode: "upstream-first", ipStack: "All",
      providerName: "zengjt"),
    SponsorServerNode(
      url: "https://bsb.rhinelab.top", owner: "cartethyia4396", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "Aliyun-ESA-Global", mode: "", ipStack: "All",
      providerName: "hsin"),
    SponsorServerNode(
      url: "https://bsb.wufeng.site", owner: "wufeng5702", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "Cloudflare", mode: "upstream-first", ipStack: "All",
      providerName: "wufeng5702"),
    SponsorServerNode(
      url: "https://bsb.cerha.cc.cd", owner: "magicdan3688", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "Cloudflare", mode: "upstream-first", ipStack: "All",
      providerName: "magicdan3688", providerURL: "https://github.com/magicdan3688"),
    SponsorServerNode(
      url: "https://mirror.yqu.moe", owner: "Pzufhegfe", upstreamUrl: "https://bsb.prts.cc",
      role: "mirror", region: "JP", mode: "upstream-first", ipStack: "IPv4",
      providerName: "Pzufhegfe"),
  ]

  private struct RemoteCatalogPayload: Decodable {
    struct Entry: Decodable {
      struct Provider: Decodable {
        let name: String?
        let url: String?
      }
      let owner: String?
      let url: String
      let upstreamUrl: String?
      let role: String?
      let region: String?
      let mode: String?
      let ipStack: String?
      let provider: Provider?
    }
    let updatedAt: String?
    let servers: [Entry]
  }

  static func fetchRemote() async throws -> (updatedAt: String, nodes: [SponsorServerNode]) {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 8
    config.timeoutIntervalForResource = 12
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.httpShouldSetCookies = false
    APIProxy.current().apply(to: config)
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }

    var lastError: Error = ServiceError("无法获取官方节点列表")
    for source in remoteSources {
      do {
        var req = URLRequest(url: source, timeoutInterval: 8)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("LiLite-SponsorBlock/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
          data.count <= 512 * 1024 else {
          lastError = ServiceError("节点列表响应异常")
          continue
        }
        let payload = try JSONDecoder().decode(RemoteCatalogPayload.self, from: data)
        let parsed: [SponsorServerNode] = payload.servers.compactMap { entry in
          let canonical = SponsorServerNode.canonical(entry.url)
          guard SelfHostedServiceURL.parse(canonical) != nil else { return nil }
          return SponsorServerNode(
            url: canonical,
            owner: entry.owner ?? "",
            upstreamUrl: entry.upstreamUrl ?? "",
            role: entry.role ?? "mirror",
            region: entry.region ?? "",
            mode: entry.mode ?? "",
            ipStack: entry.ipStack ?? "",
            providerName: entry.provider?.name ?? "",
            providerURL: entry.provider?.url ?? "",
            enabled: true,
            isCustom: false
          )
        }
        guard !parsed.isEmpty else { continue }
        return (payload.updatedAt ?? builtInUpdatedAt, parsed)
      } catch {
        lastError = error
      }
    }
    throw lastError
  }
}

/// Manages ordered SponsorBlock endpoints, failover circuit breaker, and rolling status history.
@MainActor
final class SponsorNodeMonitor: ObservableObject {
  static let shared = SponsorNodeMonitor()
  static let serversKey = "sponsor.servers"
  static let autoFailoverKey = "sponsor.autoFailover"
  static let catalogUpdatedKey = "sponsor.catalogUpdatedAt"

  @Published private(set) var nodes: [SponsorServerNode] = []
  @Published private(set) var health: [String: SponsorNodeHealth] = [:]
  @Published private(set) var activeServerURL: String?
  @Published private(set) var checkingURLs: Set<String> = []
  @Published private(set) var isProbingAll = false
  @Published private(set) var isSyncingCatalog = false
  @Published private(set) var catalogUpdatedAt: String = SponsorServerCatalog.builtInUpdatedAt
  @Published private(set) var lastCheckedAt: Date?
  @Published var lastSyncMessage: String?

  private var trippedUntil: [String: TimeInterval] = [:]
  private let tripCooldownSeconds: TimeInterval = 90
  private var saveHistoryTask: Task<Void, Never>?

  private static var historyFileURL: URL {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("LiLite", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("sponsor_node_status.json")
  }

  private init() {
    loadNodes()
    loadHistory()
  }

  var autoFailover: Bool {
    get {
      if UserDefaults.standard.object(forKey: Self.autoFailoverKey) == nil { return true }
      return UserDefaults.standard.bool(forKey: Self.autoFailoverKey)
    }
    set {
      UserDefaults.standard.set(newValue, forKey: Self.autoFailoverKey)
      objectWillChange.send()
    }
  }

  var enabledNodes: [SponsorServerNode] {
    nodes.filter(\.enabled)
  }

  var primaryServerURL: String {
    enabledNodes.first?.url ?? nodes.first?.url ?? SponsorAPIRequest.defaultServer
  }

  var operationalCount: Int {
    enabledNodes.filter {
      let s = health[$0.url]?.state
      return s == .operational || s == .degraded
    }.count
  }

  var checkedEnabledCount: Int {
    enabledNodes.filter { health[$0.url]?.latest != nil }.count
  }

  var averageEnabledLatencyMs: Int? {
    let values = enabledNodes.compactMap { node -> Int? in
      guard let sample = health[node.url]?.latest,
        sample.state == .operational || sample.state == .degraded else { return nil }
      return sample.latencyMs
    }
    guard !values.isEmpty else { return nil }
    return values.reduce(0, +) / values.count
  }

  /// Returns a compact status summary string for the Settings row.
  var summaryText: String {
    let total = enabledNodes.count
    guard total > 0 else { return "无启用节点" }
    if checkedEnabledCount == 0 {
      return "\(total) 个节点"
    }
    let ok = operationalCount
    if let avg = averageEnabledLatencyMs {
      return "\(ok)/\(total) 可用 · \(avg)ms"
    }
    return "\(ok)/\(total) 可用"
  }

  private func loadNodes() {
    let d = UserDefaults.standard
    catalogUpdatedAt = d.string(forKey: Self.catalogUpdatedKey) ?? SponsorServerCatalog.builtInUpdatedAt
    if let data = d.data(forKey: Self.serversKey),
       let decoded = try? JSONDecoder().decode([SponsorServerNode].self, from: data),
       !decoded.isEmpty {
      nodes = decoded
    } else {
      var list = SponsorServerCatalog.builtIn
      if let legacyRaw = d.string(forKey: "sponsor.server") {
        let legacy = SponsorServerNode.canonical(legacyRaw)
        if !legacy.isEmpty, SelfHostedServiceURL.parse(legacy) != nil,
           legacy != "https://www.bsbsb.top",
           !list.contains(where: { $0.url.caseInsensitiveCompare(legacy) == .orderedSame }) {
          list.insert(
            SponsorServerNode(
              url: legacy, role: "custom", providerName: URL(string: legacy)?.host ?? legacy,
              enabled: true, isCustom: true),
            at: 0)
        }
      }
      nodes = list
      saveNodes(syncLegacyServer: false)
    }
  }

  private func saveNodes(syncLegacyServer: Bool = true) {
    let d = UserDefaults.standard
    if let data = try? JSONEncoder().encode(nodes) {
      d.set(data, forKey: Self.serversKey)
    }
    d.set(catalogUpdatedAt, forKey: Self.catalogUpdatedKey)
    if syncLegacyServer {
      d.set(primaryServerURL, forKey: "sponsor.server")
    }
  }

  private func loadHistory() {
    guard let data = try? Data(contentsOf: Self.historyFileURL),
          let decoded = try? JSONDecoder().decode([String: SponsorNodeHealth].self, from: data)
    else { return }
    health = decoded
    lastCheckedAt = decoded.values.compactMap { $0.latest?.timestamp }.max()
  }

  private func scheduleHistorySave() {
    saveHistoryTask?.cancel()
    let snapshot = health
    let fileURL = Self.historyFileURL
    saveHistoryTask = Task.detached(priority: .utility) {
      try? await Task.sleep(for: .milliseconds(300))
      guard !Task.isCancelled else { return }
      if let data = try? JSONEncoder().encode(snapshot) {
        try? data.write(to: fileURL, options: .atomic)
      }
    }
  }

  // MARK: - Candidate Ordering & Circuit Breaker

  /// Returns candidate URLs in priority order for a runtime request.
  /// Healthy/untested nodes come first; recently failed (tripped) nodes stay at the tail as last resort.
  func orderedCandidates(forWrite: Bool) -> [URL] {
    let now = ProcessInfo.processInfo.systemUptime
    var active = enabledNodes
    if forWrite {
      let writable = active.filter(\.supportsWrite)
      if !writable.isEmpty { active = writable }
    }
    if active.isEmpty, let first = nodes.first {
      active = [first]
    }
    if !autoFailover {
      guard let first = active.first, let url = SelfHostedServiceURL.parse(first.url) else { return [] }
      return [url]
    }
    var primary: [URL] = []
    var cooledDown: [URL] = []
    for node in active {
      guard let url = SelfHostedServiceURL.parse(node.url) else { continue }
      if let until = trippedUntil[node.url], until > now {
        cooledDown.append(url)
      } else {
        primary.append(url)
      }
    }
    return primary + cooledDown
  }

  func recordRuntimeOutcome(
    url: URL, ok: Bool, latencyMs: Int, httpStatus: Int? = nil, error: String? = nil
  ) {
    let key = SponsorServerNode.canonical(url.absoluteString)
    let now = ProcessInfo.processInfo.systemUptime
    let state: SponsorProbeState
    if ok {
      trippedUntil[key] = nil
      activeServerURL = key
      state = latencyMs >= 800 ? .degraded : .operational
    } else {
      trippedUntil[key] = now + tripCooldownSeconds
      state = .down
    }
    var entry = health[key] ?? SponsorNodeHealth()
    entry.append(SponsorProbeSample(
      timestamp: Date(),
      state: state,
      latencyMs: ok ? latencyMs : nil,
      httpStatus: httpStatus,
      detail: ok ? (httpStatus.map { "HTTP \($0)" } ?? "正常") : (error ?? "连接失败")
    ))
    health[key] = entry
    lastCheckedAt = Date()
    scheduleHistorySave()
  }

  // MARK: - Node Management

  func setEnabled(_ enabled: Bool, for url: String) {
    guard let idx = nodes.firstIndex(where: { $0.url == url }) else { return }
    nodes[idx].enabled = enabled
    saveNodes()
  }

  func moveNodes(from offsets: IndexSet, to destination: Int) {
    nodes.move(fromOffsets: offsets, toOffset: destination)
    saveNodes()
  }

  func promoteToTop(_ url: String) {
    guard let idx = nodes.firstIndex(where: { $0.url == url }) else { return }
    var node = nodes.remove(at: idx)
    node.enabled = true
    nodes.insert(node, at: 0)
    trippedUntil[node.url] = nil
    saveNodes()
  }

  func addCustomServer(rawURL: String, name: String = "", region: String = "") throws {
    let canonical = SponsorServerNode.canonical(rawURL)
    guard SelfHostedServiceURL.parse(canonical) != nil else {
      throw ServiceError("请填写有效的 HTTP 或 HTTPS 服务地址")
    }
    if let existingIdx = nodes.firstIndex(where: { $0.url.caseInsensitiveCompare(canonical) == .orderedSame }) {
      nodes[existingIdx].enabled = true
      if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        nodes[existingIdx].providerName = name.trimmingCharacters(in: .whitespacesAndNewlines)
      }
      if !region.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        nodes[existingIdx].region = region.trimmingCharacters(in: .whitespacesAndNewlines)
      }
      saveNodes()
      return
    }
    let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanRegion = region.trimmingCharacters(in: .whitespacesAndNewlines)
    let node = SponsorServerNode(
      url: canonical,
      role: "custom",
      region: cleanRegion,
      mode: "read-write",
      providerName: cleanName.isEmpty ? (URL(string: canonical)?.host ?? canonical) : cleanName,
      enabled: true,
      isCustom: true
    )
    nodes.insert(node, at: 0)
    saveNodes()
  }

  func removeNode(_ url: String) {
    nodes.removeAll { $0.url == url }
    trippedUntil[url] = nil
    if nodes.isEmpty {
      nodes = SponsorServerCatalog.builtIn
    }
    saveNodes()
  }

  func resetDefaults() {
    nodes = SponsorServerCatalog.builtIn
    trippedUntil.removeAll()
    catalogUpdatedAt = SponsorServerCatalog.builtInUpdatedAt
    saveNodes()
  }

  func sortByLatency() {
    nodes.sort { lhs, rhs in
      if lhs.enabled != rhs.enabled { return lhs.enabled && !rhs.enabled }
      let lh = health[lhs.url]
      let rh = health[rhs.url]
      let lRank = sortRank(lh?.state ?? .unknown)
      let rRank = sortRank(rh?.state ?? .unknown)
      if lRank != rRank { return lRank < rRank }
      let lMs = lh?.latencyMs ?? Int.max
      let rMs = rh?.latencyMs ?? Int.max
      if lMs != rMs { return lMs < rMs }
      return lhs.role == "primary" && rhs.role != "primary"
    }
    saveNodes()
  }

  private func sortRank(_ state: SponsorProbeState) -> Int {
    switch state {
    case .operational: return 0
    case .degraded: return 1
    case .unknown: return 2
    case .down: return 3
    }
  }

  func syncOfficialCatalog() async {
    guard !isSyncingCatalog else { return }
    isSyncingCatalog = true
    defer { isSyncingCatalog = false }
    do {
      let result = try await SponsorServerCatalog.fetchRemote()
      catalogUpdatedAt = result.updatedAt
      let remoteByURL = Dictionary(uniqueKeysWithValues: result.nodes.map { ($0.url.lowercased(), $0) })
      var merged: [SponsorServerNode] = []
      var seen = Set<String>()
      var added = 0
      // Preserve user order, enabled switches, and custom nodes while updating catalog metadata.
      for existing in nodes {
        let key = existing.url.lowercased()
        seen.insert(key)
        if var remote = remoteByURL[key] {
          remote.enabled = existing.enabled
          merged.append(remote)
        } else {
          merged.append(existing)
        }
      }
      for remote in result.nodes {
        let key = remote.url.lowercased()
        if !seen.contains(key) {
          seen.insert(key)
          merged.append(remote)
          added += 1
        }
      }
      nodes = merged
      saveNodes()
      lastSyncMessage = added > 0
        ? "已同步官方列表（\(result.updatedAt)），新增 \(added) 个节点"
        : "已是最新官方列表（\(result.updatedAt)，共 \(result.nodes.count) 个官方/社区节点）"
    } catch {
      lastSyncMessage = "同步失败：\(error.localizedDescription)"
    }
  }

  // MARK: - Live Health Probes (mirrors BilibiliSponsorBlock/server_list/scripts/availability.py)

  func probeNode(_ node: SponsorServerNode) async {
    guard !checkingURLs.contains(node.url) else { return }
    checkingURLs.insert(node.url)
    defer { checkingURLs.remove(node.url) }
    let outcome = await Self.performProbe(urlString: node.url)
    var entry = health[node.url] ?? SponsorNodeHealth()
    entry.append(outcome.sample, capabilities: outcome.capabilities)
    health[node.url] = entry
    if outcome.sample.state == .down {
      trippedUntil[node.url] = ProcessInfo.processInfo.systemUptime + tripCooldownSeconds
    } else {
      trippedUntil[node.url] = nil
    }
    lastCheckedAt = Date()
    scheduleHistorySave()
  }

  func probeAllNodes(onlyEnabled: Bool = false) async {
    guard !isProbingAll else { return }
    isProbingAll = true
    defer { isProbingAll = false }
    let targets = onlyEnabled ? enabledNodes : nodes
    let urls = targets.map(\.url)
    for url in urls { checkingURLs.insert(url) }

    await withTaskGroup(of: (String, ProbeOutcome).self) { group in
      var nextIndex = 0
      let maxConcurrent = 6
      while nextIndex < min(maxConcurrent, urls.count) {
        let target = urls[nextIndex]
        nextIndex += 1
        group.addTask { (target, await Self.performProbe(urlString: target)) }
      }
      while let (url, outcome) = await group.next() {
        checkingURLs.remove(url)
        var entry = health[url] ?? SponsorNodeHealth()
        entry.append(outcome.sample, capabilities: outcome.capabilities)
        health[url] = entry
        if outcome.sample.state == .down {
          trippedUntil[url] = ProcessInfo.processInfo.systemUptime + tripCooldownSeconds
        } else {
          trippedUntil[url] = nil
        }
        lastCheckedAt = Date()
        if nextIndex < urls.count {
          let target = urls[nextIndex]
          nextIndex += 1
          group.addTask { (target, await Self.performProbe(urlString: target)) }
        }
      }
    }
    scheduleHistorySave()
  }

  private struct ProbeOutcome: Sendable {
    let sample: SponsorProbeSample
    let capabilities: String?
  }

  private nonisolated static func performProbe(urlString: String) async -> ProbeOutcome {
    guard let base = SelfHostedServiceURL.parse(urlString) else {
      return ProbeOutcome(
        sample: SponsorProbeSample(
          timestamp: Date(), state: .down, latencyMs: nil, httpStatus: nil, detail: "地址格式无效"),
        capabilities: nil)
    }
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 6
    config.timeoutIntervalForResource = 8
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.httpShouldSetCookies = false
    APIProxy.current().apply(to: config)
    let delegate: PrivateServiceDelegate
    do {
      delegate = try PrivateServiceDelegate(service: .sponsor, url: base, denyRedirect: false)
    } catch {
      return ProbeOutcome(
        sample: SponsorProbeSample(
          timestamp: Date(), state: .down, latencyMs: nil, httpStatus: nil, detail: error.localizedDescription),
        capabilities: nil)
    }
    let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    defer { session.invalidateAndCancel() }

    let clock = ContinuousClock()
    let started = clock.now
    do {
      let readyReq = try SponsorAPIRequest.make(base: base, path: "ready", timeout: 6)
      let (_, response) = try await session.data(for: readyReq)
      let elapsed = started.duration(to: clock.now)
      let ms = max(1, Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))
      guard let http = response as? HTTPURLResponse else {
        return ProbeOutcome(
          sample: SponsorProbeSample(timestamp: Date(), state: .down, latencyMs: nil, httpStatus: nil, detail: "无效响应"),
          capabilities: nil)
      }
      if (200..<300).contains(http.statusCode) {
        let caps = await fetchCapabilitiesSummary(base: base, session: session)
        let state: SponsorProbeState = ms >= 800 ? .degraded : .operational
        return ProbeOutcome(
          sample: SponsorProbeSample(
            timestamp: Date(), state: state, latencyMs: ms, httpStatus: http.statusCode,
            detail: "GET /api/ready · HTTP \(http.statusCode)"),
          capabilities: caps)
      }
      // Older or custom BSB instances may not expose /api/ready; verify via /api/skipSegments.
      if http.statusCode == 404 {
        let fbStart = clock.now
        let fbReq = try SponsorAPIRequest.make(
          base: base, path: "skipSegments", query: ["videoID": "BV1xx411c7mD"], timeout: 6)
        let (_, fbResp) = try await session.data(for: fbReq)
        let fbElapsed = fbStart.duration(to: clock.now)
        let fbMs = max(1, Int(fbElapsed.components.seconds * 1000) + Int(fbElapsed.components.attoseconds / 1_000_000_000_000_000))
        if let fbHttp = fbResp as? HTTPURLResponse, fbHttp.statusCode == 200 || fbHttp.statusCode == 404 {
          let state: SponsorProbeState = fbMs >= 800 ? .degraded : .operational
          return ProbeOutcome(
            sample: SponsorProbeSample(
              timestamp: Date(), state: state, latencyMs: fbMs, httpStatus: fbHttp.statusCode,
              detail: "兼容探测 · HTTP \(fbHttp.statusCode)"),
            capabilities: nil)
        }
      }
      return ProbeOutcome(
        sample: SponsorProbeSample(
          timestamp: Date(), state: .down, latencyMs: ms, httpStatus: http.statusCode,
          detail: "HTTP \(http.statusCode)"),
        capabilities: nil)
    } catch {
      let msg: String
      if let urlError = error as? URLError {
        switch urlError.code {
        case .timedOut: msg = "连接超时"
        case .cannotFindHost, .dnsLookupFailed: msg = "DNS 解析失败"
        case .cannotConnectToHost: msg = "无法连接服务器"
        case .secureConnectionFailed, .serverCertificateUntrusted: msg = "TLS 证书异常"
        case .notConnectedToInternet: msg = "网络未连接"
        default: msg = urlError.localizedDescription
        }
      } else {
        msg = error.localizedDescription
      }
      return ProbeOutcome(
        sample: SponsorProbeSample(
          timestamp: Date(), state: .down, latencyMs: nil, httpStatus: nil, detail: msg),
        capabilities: nil)
    }
  }

  private nonisolated static func fetchCapabilitiesSummary(base: URL, session: URLSession) async -> String? {
    guard let req = try? SponsorAPIRequest.make(base: base, path: "capabilities", timeout: 4),
          let (data, resp) = try? await session.data(for: req),
          let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    var parts: [String] = []
    if let role = obj["role"] as? String, !role.isEmpty { parts.append(role) }
    if let writePolicy = obj["writePolicy"] as? String, !writePolicy.isEmpty { parts.append(writePolicy) }
    if let dataSource = obj["dataSource"] as? String, !dataSource.isEmpty { parts.append(dataSource) }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }
}
