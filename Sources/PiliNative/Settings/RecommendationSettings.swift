import SwiftUI

struct RecommendationSettings: View {
  @AppStorage("grid.recommendWidth") private var recWidth = 240.0
  @AppStorage("grid.cardWidth") private var cardWidth = 240.0
  @AppStorage(HomeCardStyle.featuredKey) private var featured = false
  @AppStorage("feed.retainedTip") private var tip = true
  @State private var draft = RecommendationRules.current()
  @State private var issue: String?
  @State private var creator = ""
  @Environment(\.dismiss) private var dismiss

  private static let ageOptions: [(Int, String)] = [
    (0, "不限"),
    (3, "3 天内"),
    (7, "7 天内"),
    (30, "30 天内"),
    (90, "3 个月内"),
    (180, "半年内"),
    (365, "1 年内"),
  ]

  var body: some View {
    Form {
      Section {
        LabeledContent("最短时长（秒）") {
          TextField("0", value: $draft.minimumSeconds, format: .number).keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
        }.settingAnchor("RecommendationSettings/最短时长（秒）")
        Picker("发布时间", selection: $draft.maxAgeDays) {
          ForEach(Self.ageOptions, id: \.0) { days, label in
            Text(label).tag(days)
          }
        }.settingAnchor("RecommendationSettings/发布时间")
        LabeledContent("最低播放量") {
          TextField("0", value: $draft.minimumViews, format: .number).keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
        }.settingAnchor("RecommendationSettings/最低播放量")
        SettingStepper(title: "最低点赞率", value: $draft.minimumLikePercent.asDouble, range: 0...100) { "\(Int($0))%" }
          .settingAnchor("RecommendationSettings/最低点赞率")
        TextField("屏蔽标题关键词或正则表达式", text: $draft.titlePattern)
          .settingAnchor("RecommendationSettings/屏蔽标题关键词或正则表达式")
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        Toggle("首页推荐不显示竖屏视频", isOn: $draft.hidePortrait)
          .settingAnchor("RecommendationSettings/首页推荐不显示竖屏视频")
        Toggle("推荐中豁免已关注的 UP 主", isOn: $draft.exemptFollowed)
          .settingAnchor("RecommendationSettings/推荐中豁免已关注的 UP 主")
        Toggle("同时筛选相关视频", isOn: $draft.filterRelated)
          .settingAnchor("RecommendationSettings/同时筛选相关视频")
      } header: {
        Text("推荐内容")
      } footer: {
        Text("已关注 UP 主的视频不受以上过滤，发布时间除外。")
      }.settingAnchor("RecommendationSettings/推荐内容")

      Section("分区过滤") {
        TextField("屏蔽分区关键词或正则表达式", text: $draft.zonePattern)
          .settingAnchor("RecommendationSettings/屏蔽分区关键词或正则表达式")
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
      }.settingAnchor("RecommendationSettings/分区过滤")

      Section("本机屏蔽的 UP 主") {
        HStack {
          TextField("输入 UID", text: $creator)
            .settingAnchor("RecommendationSettings/输入 UID")
            .keyboardType(.numberPad)
          Button("添加") {
            if let id = Int64(creator), id > 0 {
              draft.blockedCreators.insert(id)
              creator = ""
            }
          }.disabled((Int64(creator) ?? 0) <= 0)
        }
        ForEach(draft.blockedCreators.sorted(), id: \.self) { id in
          HStack {
            Text(String(id)).monospacedDigit()
            Spacer()
            Button("移除", role: .destructive) { draft.blockedCreators.remove(id) }
          }
        }
      }.settingAnchor("RecommendationSettings/本机屏蔽的 UP 主")

      Section {
        SettingStepper(title: "首页推荐列宽", value: $recWidth, range: 150...500, step: 10) { "\(Int($0)) 点" }
          .settingAnchor("RecommendationSettings/卡片最大列宽")
        SettingStepper(title: "其他页面列宽", value: $cardWidth, range: 150...500, step: 10) { "\(Int($0)) 点" }
        Toggle("首个推荐使用大卡片", isOn: $featured)
          .settingAnchor("RecommendationSettings/首个推荐使用大卡片")
        Toggle("标出上次刷新的位置", isOn: $tip)
          .settingAnchor("RecommendationSettings/标出上次刷新的位置")
      } header: {
        Text("卡片与排版")
      } footer: {
        Text("关闭首个大卡片时与官方客户端一样，全部推荐以双列卡片显示。")
      }.settingAnchor("RecommendationSettings/卡片样式")

      if let issue { Text(issue).foregroundStyle(.red) }
    }
    .piliCompactSettingsList()
    .navigationTitle("推荐过滤")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      Button("保存") {
        do {
          try draft.save()
          dismiss()
        } catch { issue = error.localizedDescription }
      }
    }
  }
}
