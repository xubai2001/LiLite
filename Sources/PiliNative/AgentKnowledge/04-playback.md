# 播放与播放器

## 双播放内核

- 点播（普通视频、番剧剧集等）支持 mpv 与 AVPlayer 两个内核，默认 mpv（`PlayerEngineKind` 默认 `.mpv`）。设置 key 为 `player.engine`，当前切到哪个以 `list_app_settings` 为准。
- 直播使用独立的直播播放链路（HLS/FLV），不走点播内核切换。
- 内核差异会影响部分播放能力的实际表现；回答时不要凭空断言某个内核一定支持或不支持某项能力，必要时说明“以实际播放器表现为准”。
- 视频解码支持硬件解码（`decoder.hardware`）和软件解码；解码器优先顺序在「设置 › 播放 › 画质增强 › 视频解码」里手动调整。
- Anime4K 超分辨率（`player.upscale`：关闭 / 效率 / 画质）对番剧与国创生效，需要硬件解码，HDR 视频保持原画输出。

## 画质、音质与线路

- 默认视频画质 key：Wi-Fi/有线 `media.wifiVideo`，蜂窝 `media.cellVideo`。可用的清晰度 ID/名称（`list_app_settings` 会显示允许值）：
  - 0 自动最高；127 8K 超高清；126 杜比视界；125 HDR 真彩；120 4K 超清；116 1080P60；112 1080P+高码率；80 1080P 高清；64 720P 高清；32 480P 清晰；16 360P 流畅。
- 默认音质 key：`media.wifiAudio`、`media.cellAudio`：
  - 0 自动最高；30251 Hi-Res 无损；30250 杜比全景声；30280 192K 高音质；30232 132K 标准；30216 64K 省流。
- 实际能到达的画质受账号（游客/会员）、片源、网络和版权限制；不要承诺一定能播放某个清晰度。
- 直播清晰度和直播 CDN 是手动设置（「设置 › 播放 › 默认画质与音质 › 直播」和「网络与支持 › 网络连接 › 直播 CDN」）；AI 设置表没有这些 key。
- 视频编码优先顺序也在手动设置里（Wi-Fi/蜂窝可分别排序）；AI 可调用 `get_video_detail` 等读取视频信息，但不能改编码顺序。
- 视频线路：可在「网络与支持 › 网络连接 › 视频线路」里选线/测速，AI 可调 `vod.speedTest`（进入选线页自动测速）和 `vod.independentAudio`（音频单独选线），不能直接切换指定线路。

## 字幕

- 默认字幕偏好 `caption.preference`：0 默认关闭 / 1 优先人工字幕 / 2 跳过 AI 字幕 / 3 静音时允许 AI 字幕。
- 字幕字号 `play.subtitleSize`；字幕样式（颜色、描边、窗口、位置等）在「设置 › 弹幕与字幕 › 字幕样式」手动设置，不在 AI 设置表里。
- 视频可能没有字幕，或只有 B 站提供的 AI 字幕；没有字幕时如实说明，不要编造字幕内容。
- 字幕样式偏好只影响本机显示，不改变视频原始字幕。

## 弹幕

- 显示开关：全局默认 `video.danmaku.enabled`；播放器内也可临时开关当前视频弹幕。
- 外观：字号 `dm.fontSize`、全屏字号 `dm.fullFontSize`、不透明度 `dm.opacity`、显示区域 `dm.area`、点按悬停 `dm.tap`、画中画时停弹幕 `dm.quietPiP`。
- 屏蔽：滚动/顶部/底部/特殊弹幕（`dm.hideScroll` / `dm.hideTop` / `dm.hideBottom` / `dm.hideSpecial`）、仅白色/屏蔽彩色（`dm.monochrome`）、合并重复（`dm.merge`）、密集弹幕（`dm.dense`）、滚动停留时长 `dm.duration`、最低权重 `dm.minimumWeight`、关键词 `dm.blocked`（换行分隔）。
- 手动项：弹幕速度、字重、描边、行高、固定弹幕改滚动、等速移动、正则/发送者屏蔽、账号屏蔽规则等，在「设置 › 弹幕与字幕 › 弹幕样式/弹幕屏蔽」里。
- 点按弹幕可悬停查看并操作：点赞、复制、撤回自己发送的弹幕、举报、跳转到弹幕时间点等（需要对应权限/接口）。
- 发送弹幕：当前视频页可以发送；AI 工具为 `send_danmaku`（文本，可选时间和模式 scroll/top/bottom），发送前会按权限模式确认。账号未登录或接口受限时会失败，不要声称已发送。
- 读取弹幕：AI 工具 `get_video_danmaku` 可读取当前视频的高权重弹幕或某个时间点附近的弹幕。

## 播放手势与全屏

- 双击左右快进/快退（`player.quickDouble`，步长 `player.seekStep` 秒，1–180）；上下滑动调节亮度和音量（`player.slideLevels`）；长按倍速（`player.doubleSpeed` 使用当前倍速两倍，或 `player.holdSpeed` 固定倍速）；拖动进度条预览缩略图（`player.seekPreview`）；高能进度条（`player.trend`）；双指捏合缩小画面（`player.shrink`）；播放画面延伸到屏幕边缘（`player.edgeToEdge`）。
- 手动项：横滑灵敏度（`player.slideRange`、`player.relativeSeek`、`player.seekCurve` 等）在「手势」页；底部进度条显示方式和控件延长显示在「播放控件」页。
- 全屏：开始播放自动进入全屏（`theater.autoEnter`）、播完退出全屏（`theater.autoExit`，默认开启）、上下滑动切换全屏（`theater.swipe`）及反转方向（`theater.reverseSwipe`）、电量/互动栏/锁定/截图按钮（`theater.battery` / `theater.actionBar` / `theater.lockButton` / `theater.captureButton`）。全屏方向 `theater.orientation` 是手动项。
- 全屏锁定按钮用于避免误触；截图按钮截取当前画面（保存需要照片权限）。

## 详情页内容

- `detail.summary`：显示视频总结。这里的“视频总结”指 B 站官方返回的视频总结（`get_video_detail` 也会尝试读取），不是内置 AI Agent 自己生成的总结；没有官方总结时不显示，不能编造。
- `detail.chapters`：视频章节；`detail.related`：相关推荐；`detail.replies`：评论入口；`detail.online`：正在观看人数；`detail.argue`：视频争议提示；`detail.expandIntro`：默认展开简介；`detail.coinLike`：投币时同时点赞；`detail.quickFav`：快速收藏；`detail.dark`：详情页深色外观。
- 手动项：横屏展开简介、快速收藏夹、番剧评论、选集倒序后从首集/末集播放等。

## 后台播放、画中画与锁屏控件

- `play.background`：进入后台继续播放（需要系统后台音频权限，Info.plist 已声明 audio 后台模式）。
- `play.autoPiP`：切后台自动进入画中画；`play.pauseWhenBackground`：切到后台暂停（返回继续，画中画和后台收听除外）；`play.systemMedia`：锁屏与控制中心播放控件（默认开启）。
- `dm.quietPiP`：画中画时暂停/屏蔽弹幕。
- 画中画能否进入取决于系统与当前播放管线；不要保证所有视频都支持。

## 定时关闭

- 位置：播放器/页面面板里的「定时关闭」；AI 工具 `manage_sleep_timer`（status / set / cancel）。
- 预设：禁用、15、30、45、60 分钟，以及自定义时分；可设置“额外等待视频播放完毕”；到期动作：暂停播放 / 返回首页 / 退出应用。倒计时范围 1–1499 分钟。
- 定时器可绑定到视频或直播；直播没有“播完当前集”语义，`after_item` 仅在视频场景有效。到期时按用户所选动作执行。
- AI 设置不会自动取消定时器，除非明确调用工具 cancel。

## 听视频（纯音频队列）

- 入口：视频详情页的「听视频」；也可由 AI 的 `enqueue_listen` / `control_listen_queue` 管理。
- 支持后台/锁屏播放、播放队列、播放模式（播完暂停 / 顺序播放 / 单曲循环 / 列表循环 / 随机播放，key `listen.repeat` 为手动项）、播放器音量、倍速 0.5–2.0×、歌词、定时关闭、清空队列等。
- 队列支持多 P 视频按分 P 播放；可加入视频、查看队列、切上一首/下一首、调节速度、清空并停止。
- `listen.repeat` 不在 AI 设置表中，需要手动调整播放模式；AI 可通过 `control_listen_queue` 切歌、暂停、设倍速、清空，但不能改播放模式 key。

## 投屏（DLNA / AirPlay）

- 视频播放器/房间有投屏入口：搜索局域网 DLNA/UPnP 设备，手动添加电视 IP 或设备描述地址，使用电视音量和播放控制，断开/重连，或交回系统播放器；也可选择 AirPlay 播放视频或仅输出声音。
- 自动发现依赖本地网络权限和 Bonjour/SSDP 多播；在签名/设备缺少组播授权时可能只能手动添加设备。
- 投屏失败要提示网络、设备响应和设备授权等问题；不要声称已连接成功，除非工具/UI 明确返回。

## 空降助手（SponsorBlock）

- 默认关闭；基于 BilibiliSponsorBlock 社区标注，自动跳过广告/赞助、片头、片尾、三连提醒、精彩时刻等片段。
- AI 可调：`sponsor.enabled`、`sponsor.auto`（自动/手动跳过）、`sponsor.minimum`（最短自动跳过秒数，0–120）、`sponsor.toast`、`sponsor.autoFailover`（节点失败自动切换）。
- 手动项：节点管理（自定义/启用/置顶/延迟）、每类片段的处理方式（总是跳过 / 跳过一次 / 手动跳过 / 仅显示 / 禁用）、贡献和投票等。
- AI 可以用 `mark_skip_segments` 为当前视频在进度条上标记片段（需要当前视频上下文），但这只是本机标记，不等同于向 SponsorBlock 提交/投票。

## 官方 AI 视频总结 vs 内置 AI Agent

- 「B 站官方视频总结」：由 B 站接口返回，能否显示取决于视频和接口；设置 `detail.summary` 控制详情页是否展示，AI 工具 `get_video_detail` 可尝试读取。
- 「内置 AI Agent」：用户在设置里配置自己的模型服务商/API Key，可读取字幕、弹幕、评论、视频详情等并总结；生成内容可能不准确，引用时应使用带时间戳的要点并避免编造。

## 源码依据

`Sources/PiliNative/Playback/PlaybackEngine.swift`、`Playback/PlaybackOptions.swift`、`Playback/SubtitlePreference.swift`、`Playback/Captions.swift`、`Playback/PlayerGestures.swift`、`Settings/SettingsCategories.swift`（全屏、手势、画面布局）、`Playback/ViewportSettings.swift`、`Playback/SleepTimer.swift`、`Audio/AudioSequence.swift`、`Audio/ListenQueue.swift`、`Audio/ListenView.swift`、`Playback/Cast.swift`、`Playback/SponsorSegments.swift`、`Playback/SponsorServerStore.swift`、`Playback/UpscaleSession.swift`、`Agent/AgentVideoContext.swift`、`Agent/AgentTools.swift`。
