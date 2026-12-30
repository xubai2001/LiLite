# 常见问题、限制与使用规则

## 回答关于轻哩自身问题时

- 先查本知识库：功能、设置位置、设置 key、版本差异、限制、排障都要以知识库和工具结果为准。
- 改设置前先调用 `list_app_settings` 确认精确 key、当前值和允许值；不要凭印象拼 key 或设置名称。
- 区分“已支持”“当前源码快照没有”“需要登录/权限”“需要手动设置”；不确定时明确说不确定，不要编造功能、路径或效果。
- 只有工具返回成功才能说“已完成”；失败要说明原因。对不可撤销的写操作（投币、评论、弹幕、删除历史等）要特别提醒。
- 设置位置一律写成「设置 › 一级 › 二级」的形式，方便用户按路径找到；设置首页有搜索框，可按名称搜索。

## AI 不能改的设置（需要手动）

AI 设置工具覆盖 157 项 key（见「02-settings-keys」），以下常见设置不在这 157 项里，**不要声称已经改好**，应告诉用户手动路径：

| 设置 | 手动路径 | 说明/相关 key |
| --- | --- | --- |
| 字体与字号 | 设置 › 外观 › 字体与字号 | 系统字体/已安装字体/导入 TTF/TTC/OTF、字重、字号（`appearance.typeface`） |
| 导航布局细节 | 设置 › 导航与手势 › 导航布局 | 主栏目排序/增删、首页频道排序、我的页分组、启动栏目、侧边栏等（`navigation.layout`；AI 只能改其中少数字段） |
| 字幕样式 | 设置 › 弹幕与字幕 › 字幕样式 | 字幕颜色、描边、窗口、位置等（`caption.*`） |
| 页面动画与回弹 | 设置 › 导航与手势 › 页面动画与回弹 | 过渡效果、滚动回弹参数等 |
| 接口代理 / 证书 / 重试 | 设置 › 网络与支持 › 网络连接 | `network.httpProxy`、`network.allowInvalidCertificates`、`network.retryCount`、`network.retryDelay` |
| 视频线路 / 直播 CDN / 直播清晰度 | 设置 › 播放 › 默认画质与音质；网络与支持 › 网络连接 | `vod.line`、`live.cdn`、`media.*Live` 等 |
| 解码优先顺序 | 设置 › 播放 › 画质增强 › 视频解码 | 可拖动顺序；AI 只能开关硬件解码 |
| 音量均衡 | 设置 › 播放 › 音量与均衡 | `audio.normalization`、`audio.fallbackNormalization` |
| 缓冲与音画同步 | 设置 › 播放 › 缓冲与音画同步 | `play.bufferSeconds`、`live.bufferSeconds`、音画同步模式 |
| 空降节点 / 每类片段规则 | 设置 › 播放 › 空降助手 | 节点增删/启用/置顶、每类片段的处理方式（总是跳过/跳过一次/手动跳过/仅显示/禁用）、贡献/投票 |
| 键盘与鼠标 | 设置 › 播放 › 键盘与鼠标 | `player.keyboard`、`player.scrollVolume` |
| 播放器手势细节 | 设置 › 播放 › 手势 | `player.slideRange`、`player.relativeSeek`、`player.seekCurve` 等 |
| 全屏方向 / 其他播放项 | 设置 › 播放 › 全屏 / 画面布局 | `theater.orientation`、`layout.member`、`player.longControls` 等 |
| 通知未读筛选 | 设置 › 通知 › 未读提醒 | 哪些消息计入未读数（`badge.messageMask`） |
| 图片更多选项 | 设置 › 内容与评论 › 图片与实况照片 | 横屏面板查看、长按缩略图菜单、图片保存位置等（`images.sidePreview`、`images.longMenu`、`images.cacheBytes`） |
| 评论/动态更多选项 | 设置 › 内容与评论 › 评论设置/动态筛选 | 评论折叠行数、番剧评论、发布后公开可见性检查、动态争议/操作栏等 |
| 账号用途 / 设备标识 | 设置 › 账号与隐私 › 切换与退出账号 › 账号用途；客户端设备标识 | `buvid`、主账号/记录观看/首页推荐/视频取流 |
| 听视频播放模式 | 设置或听视频面板 | `listen.repeat`（播完暂停/顺序/单曲/列表/随机） |
| 观看历史同步 | 观看历史页/设置 | `history.sync`（默认为 true） |
| WebDAV 备份 / 数据包 / 设置导入导出 | 设置 › 存储与备份 | `backup.dav.*`、数据包、导出/恢复设置 |
| 图片缓存上限 / 清理 | 设置 › 存储与备份 › 图片缓存 | 图片缓存容量与清理（AI 只能清空图片缓存） |
| 登录信息导入导出、重置本机数据 | 设置 › 关于 › 关于与数据管理 | 重置会清除账号/设置/记录/草稿（已下载视频保留） |

如果用户要改的是上表内容：先说明“这个选项不在 AI 设置工具里”，给出路径并让用户手动操作；不要调用 `update_app_settings` 传一个猜测 key。

## 已知限制与边界

- **第三方客户端**：B 站接口、风控、版权和会员限制会影响功能；接口错误（未登录、权限不足、服务不可用、风控）时应转述错误，不能编造结果。
- **账号权限**：个人数据（稍后再看、历史、收藏夹、动态、私信等）与写操作需要登录对应账号；游客只能使用公开数据。账号用途可让推荐、历史、取流使用不同账号。
- **AI Agent**：需要配置模型 API Key；模型必须支持工具调用；视觉需要模型与视频上下文；工具轮次默认 8（最大 16）；只带最近约 16 条对话消息；部分能力没有工具（私信、发布动态、下载、投屏、备份等）。
- **插件与主题商店**：`docs/plugins.md`、`docs/themes.md` 描述了插件 JS API 和主题包/商店；当前公开源码快照没有插件运行时和主题商店实现，设备上是否可用以设置页实际入口为准（GitHub 版可能包含）。
- **平台**：当前源码部署目标是 iOS 26.0；README 的 iOS 17+ 徽章与源码不一致，兼容性以实际安装包为准。Mac 版在独立仓库 LiLite-Mac。
- **版本差异**：公开源码快照可能落后于 TestFlight / GitHub 发布版；本知识库基于当前仓库源码（版本 1.0.26）。如果设备 UI 与知识库不同，以设备为准并说明知识库可能过时。
- **AI 内容**：模型的总结、翻译、识别广告等结果可能出错；引用视频时间点/结论时需结合字幕、评论、弹幕或画面，不要编造。
- **官方 AI 视频总结**：由 B 站返回，和内置 Agent 无关；没有返回时不能显示，AI 也不能“补造”官方总结。
- **离线缓存**：受账号/授权/版权限制；切换账号或授权变化可能需要重新获取授权再缓存；无网络时可播放已缓存内容。
- **诊断日志**：只在本机，可复制/清空；不应包含账号凭据。不要向用户索要密码、Cookie 或 API Key。

## 常见问答

**问：怎么把设置改成深色/纯黑？**
答：可让 Agent 用 `update_app_settings` 改 `appearance` 为 `dark`、`appearance.pureBlack` 为 `true`；手动路径是「设置 › 外观 › 主题/主题装扮」或「深色与阅读」。

**问：怎么开启 120Hz？**
答：key `display.force120`；路径「设置 › 外观 › 刷新率」。设备最高刷新率 ≤60Hz 时开关会被禁用或无效，低电量/过热时系统也会降频。

**问：怎么换播放器内核（mpv/AVPlayer）？**
答：key `player.engine`（值为 `mpv` 或 `avplayer`）；路径「设置 › 播放 › 播放器内核」。直播不受该设置影响。

**问：怎么自动跳过广告/片头片尾？**
答：打开 `sponsor.enabled` 和 `sponsor.auto`；路径「设置 › 播放 › 空降助手」。还需要启发式片段数据/节点可用；数据缺失时不会跳过。AI 也可以用 `mark_skip_segments` 给当前视频手动打标记。

**问：为什么没有字幕/AI 总结？**
答：先确认视频是否提供字幕（人工或 AI 字幕）与官方总结；`caption.preference` 只控制偏好，`detail.summary` 只控制显示开关。没有的内容不能编造。

**问：怎么导出备份/改 WebDAV？**
答：手动去「设置 › 存储与备份」（WebDAV 备份/导出设置/恢复）或「设置 › 关于 › 关于与数据管理」。AI 没有这些工具，不能代操作。

**问：AI 能帮我下载视频/投屏/发私信/发动态吗？**
答：当前工具不能。可以帮你导航到对应页面（如 `downloads`、`inbox`、动态页），但下载、投屏、私信、发布动态需要你手动完成。

**问：插件/主题商店在哪里？**
答：当前仓库快照没有插件运行时和主题商店代码，仅有文档说明；请在设备的设置页确认是否有「插件」「主题商店」入口。不要根据文档断言一定存在。

**问：AI 的 API Key 会泄露吗？**
答：Key 保存在本机钥匙串，经网络直接发送给你选择的模型服务商；不会发给轻哩服务器。对话和工具结果会发给该服务商，请只使用你信任的服务商。不要向他人索要或分享 API Key。

**问：为什么切换账号后 Agent 配置/对话变了？**
答：Agent 配置、API Key、对话按账号隔离；未单独配置的账号复用游客配置/Key。这是设计行为。

**问：AI 改设置后没生效/显示不一致？**
答：请先用 `list_app_settings` 查当前值；确认 key 在 157 项内、值在允许范围内。部分设置需要重启页面或系统权限（如刷新率、边到边）；如果仍不一致，以 `list_app_settings` 的实时值为准并如实告诉用户。

**问：如何避免 AI 编造？**
答：使用本知识库和工具；回答功能前先查知识库，改设置前先查 list，读取 B 站内容前先调用对应读取工具，失败就说失败。知识库未覆盖的内容可明确说“不确定”，并建议手动查看设置页。

## 源码依据

`Sources/PiliNative/Agent/AgentAppSettings.swift`、`Agent/AgentAppTools.swift`、`Agent/AgentRunner.swift`、`Settings/SettingsCategories.swift`、`Settings/Settings.swift`、`Settings/ConnectionSettings.swift`、`Settings/MediaProfilePanel.swift`、`Settings/WebBackup.swift`、`Playback/SponsorSegments.swift`、`Playback/SponsorServerStore.swift`、`Playback/ViewportSettings.swift`、`Settings/RecommendationSettings.swift`、`Settings/ReplyFilterPanel.swift`、`Social/FeedDirectory.swift`、`Settings/AudioLevelSettings.swift`、`Discover/SearchView.swift`、`README.md`、`docs/plugins.md`、`docs/themes.md`。
