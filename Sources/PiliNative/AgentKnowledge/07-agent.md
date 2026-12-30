# 内置 AI Agent

## 入口与作用域

- 全局 Agent：开启 `agent.showInProfile` 后出现在「我的」；开启 `agent.longPressTabBar` 后可长按底部导航栏打开。
- 视频 AI 助手：播放/详情页工具栏的 AI 助手（sparkles 图标）打开；自动绑定当前视频上下文（标题、BV、分 P、UP 主、播放进度、字幕、弹幕、评论、画面帧）。
- 配置位置：`设置 › AI Agent 助手`。
- 对话按 B 站账号隔离；视频上下文对话按 BV 号区分。支持历史对话、新建对话。
- 对话与配置保存在本机；每个账号最多保留 40 个会话，截图帧只保留最近几轮。对话不会跨设备同步。

## 模型配置

- 服务商与默认值：
  | 服务商 | 默认接口地址 | 默认模型 | 说明 |
  | --- | --- | --- | --- |
  | DeepSeek | `https://api.deepseek.com/v1` | `deepseek-chat` | OpenAI 兼容；切换服务商时视觉默认关闭 |
  | OpenAI | `https://api.openai.com/v1` | `gpt-4.1-mini` | OpenAI 协议；支持视觉 |
  | Anthropic Claude | `https://api.anthropic.com` | `claude-sonnet-4-5` | 原生 Messages API；支持视觉、Prompt Caching |
  | Google Gemini | `https://generativelanguage.googleapis.com/v1beta/openai` | `gemini-2.5-flash` | 走 OpenAI 兼容接口；支持视觉 |
  | 自定义 | 无（需填） | 无（需填） | OpenAI 兼容接口；填到 `/v1` 级别或完整 `/chat/completions` |
- 接口地址为空时用服务商默认值；也可以填自定义中转地址。模型为空时用服务商默认模型。
- API Key 存在本机钥匙串，按账号 + 服务商区分；某个账号没配时复用游客（未登录）的 Key。API Key 会随请求发送给所选服务商，不会发到轻哩自己的服务器。
- “保存并测试连接”会给模型发一条 `ping`；成功会显示耗时和回复预览。
- 配置项（`AgentConfig`）包含：provider、baseURL、model、permissionMode、maxToolRounds（默认 8，范围 2–16）、enableVision（默认 true）、enablePromptCache（默认 true）、temperature（默认 0.4；设置页范围 0–1.5）、systemPersona（个性化偏好，附加到系统提示词）。
  - `enablePromptCache` 只在 Anthropic 协议下显示/生效。
  - 切换到某服务商时，视觉开关会按该服务商的默认能力初始化（DeepSeek 为关，其余为开）。
  - 配置按账号保存；未配置时复用游客配置。
  - 思考型模型（如 `deepseek-reasoner`、OpenAI o1/o3/o4 系列）请求时不发送温度参数，以免被接口拒绝。
- 模型必须具备函数/工具调用（function calling / tool use）能力；否则无法调用 Agent 工具。自定义服务商需自行保证 OpenAI 兼容协议下的工具调用。
- 视觉：只有打开“允许附带视频画面截帧”、处于视频上下文且当前模型支持图片输入时，发送时才能附上当前画面；截帧来自当前正在播放的视频。截帧失败会退回纯文字提问。

## 写入权限模式

- 安全模式（`safe`，默认）：只读工具自动执行；所有写入/修改 B 站的操作先生成预览清单，用户确认后才执行。
- 自动模式（`auto`）：点赞、加入稍后再看等低风险且可撤回的操作自动执行；移除、批量修改等仍先确认。
- YOLO 模式（`yolo`）：全部工具与写入操作自动执行，无需二次确认。
- 权限模式只控制“是否确认”，不会增加 B 站账号权限；未登录或权限不足时仍会失败。
- 可撤销范围取决于工具：设置修改、点赞、稍后再看、收藏、关注/取关/拉黑等有撤销能力；投币、三连、发评论、发弹幕、删除历史等通常不可撤销，或撤销能力有限。
- 工具失败时要转述错误并说明未执行成功，不能声称已经完成。

## 工具清单

### 应用与系统

| 工具 | 作用 |
| --- | --- |
| `list_app_settings` | 查询 157 项可调设置的 key、当前值、允许值；可按分类、关键词过滤 |
| `update_app_settings` | 一次批量修改多个设置；返回变更卡片，可撤销 |
| `reset_app_settings` | 将指定设置恢复默认；可撤销 |
| `get_app_state` | 读取当前标签页、登录账号列表、当前播放视频与进度、定时关闭、听视频队列、图片缓存占用和核心设置快照 |
| `manage_accounts` | 列出已保存账号/切换账号/切游客 |
| `clear_app_cache` | 清空搜索历史、图片缓存或两者 |
| `navigate_app` | 切换主标签页、返回首页、打开设置/功能页面，或打开视频/UP 主/直播间/搜索/排行/链接 |
| `control_player` | 查询并实时控制当前视频：播放/暂停、跳转、倍速、静音/音量、弹幕开关、字幕轨、画质、全屏、重载、切分 P |
| `manage_sleep_timer` | 查询/设置/取消定时关闭（1–1499 分钟，可等当前视频播完，动作：暂停/返回首页/退出应用） |
| `control_listen_queue` | 查看/播放/暂停/切歌/调倍速/清空/加入听视频队列 |

`navigate_app` 的目标：`home`、`dynamics`、`mine`、`return_home`、`settings`、`appearance_settings`、`playback_settings`、`danmaku_settings`、`content_settings`、`search_notice_settings`、`account_privacy_settings`、`storage_backup_settings`、`network_support_settings`、`about_settings`、`agent_settings`、`account_management`、`listen`、`inbox`、`watch_later`、`favorites`、`history`、`downloads`、`login`、`ranking`、`live_directory`、`search`、`video`、`creator`、`live_room`、`url`。

`control_player` 的动作：`status`、`play`、`pause`、`toggle`、`seek`、`seek_relative`、`set_rate`（0.25–5×）、`mute`、`unmute`、`set_volume`、`toggle_danmaku`、`list_subtitles`、`select_subtitle`、`switch_quality`、`fullscreen`、`exit_fullscreen`、`reload`、`switch_part`。

### 视频与 B 站读取

| 工具 | 作用 |
| --- | --- |
| `get_current_video_context` | 读取当前视频详情、分 P、简介、进度、字幕/弹幕概览 |
| `get_video_detail` | 按 BV 号读取完整视频信息（标题、UP 主、统计、简介、分 P、官方 AI 总结） |
| `get_video_subtitles` | 读取带时间戳字幕：summary / around / range / search |
| `get_video_comments` | 读取评论（热度/时间排序，含置顶、点赞/回复数） |
| `get_video_danmaku` | 读取当前视频弹幕（高权重采样或某时间点附近） |
| `search_videos` | 搜索 B 站视频，返回原生视频卡片 |
| `get_up_videos` | 查看指定 UP 主投稿 |
| `get_popular_videos` | 查看全站热门 |
| `get_watch_later` | 读取稍后再看 |
| `get_watch_history` | 读取观看历史 |
| `get_favorite_folders` | 列出收藏夹或读取指定收藏夹内容 |
| `get_dynamics_feed` | 读取关注动态或指定 UP 主空间动态 |
| `get_live_rooms` | 获取推荐直播间列表 |
| `get_user_relations` | 查看关注/粉丝列表 |

### B 站写入与视频播放

| 工具 | 作用 |
| --- | --- |
| `like_video` | 点赞/取消点赞 |
| `manage_favorite` | 加入/移出收藏夹 |
| `manage_watch_later` | 批量加入/移出稍后再看 |
| `coin_video` | 投币（1/2 枚，可同时点赞） |
| `triple_like_video` | 一键三连（赞 + 币 + 藏） |
| `manage_follow` | 关注/取关/拉黑/取消拉黑 UP 主 |
| `post_comment` | 发表评论或回复 |
| `send_danmaku` | 发送弹幕 |
| `manage_history` | 暂停/恢复观看历史记录、删除指定视频历史 |
| `create_favorite_folder` | 新建收藏夹 |
| `seek_player` | 当前视频跳转到指定秒数 |
| `mark_skip_segments` | 在当前视频进度条上标记广告/片头/片尾/精彩时刻等片段 |
| `enqueue_listen` | 把视频加入听视频队列 |

## 能力范围与边界

AI 能做的：

- 修改 157 项应用设置（以 `list_app_settings` 返回为准），并撤销本次修改。
- 打开/切换页面、返回首页、打开视频/UP 主/直播间/搜索/排行榜/链接。
- 实时控制当前视频播放器、定时关闭、听视频队列、切换账号、清缓存。
- 读取视频详情、字幕、弹幕、评论、动态、直播推荐、关注/粉丝、历史、收藏夹、稍后再看、热门、搜索。
- 在权限模式允许时执行点赞、投币、三连、收藏、稍后再看、关注/拉黑、评论、弹幕、历史管理、新建收藏夹、标记跳过片段。

AI 不能做的（不要声称已做）：

- 读取/发送私信、读取通知列表、发布/转发动态、投票、发弹幕之外的所有动态操作、编辑个人资料/头像/空间隐私、管理登录设备。
- 下载/删除离线缓存、投屏、导出/导入设置、WebDAV、数据包、备份恢复。
- 修改未注册的设置 key（字体、字幕样式、接口代理、证书、WebDAV、空降节点/每类片段规则、导航布局、账号用途、图片保存位置、通知未读筛选等）。
- 订阅番剧、购买/充值/送礼/上舰、删除账号、发布主题/插件，或执行任何工具列表之外的操作。
- 直接读取任意界面截图（只有视频上下文可截取当前画面帧），也不能保证看到 UI 上的实时内容。
- 绕过 B 站权限、会员限制、版权限制或风控；工具失败时应如实说明原因（登录、权限、接口错误等）。

## 上下文与限制

- 每轮请求只携带最近约 16 条可见对话消息（加上本次运行的 tool 调用/结果）；很久之前的内容可能不在上下文中，需要时可请用户复述或新建对话。
- 多轮工具调用受“最大工具调用轮次”限制（默认 8，最大 16）；达到上限后会提示继续追问。
- 工具的读取结果通常经过摘要/截断（例如评论默认 20 条、最多 30 条；视频弹幕默认 45 条）；需要更多信息时用参数调整。
- 用户选择/配置的模型可能不支持工具调用、视觉或长上下文；Agent 的可用性取决于该模型和网络。
- 在视频上下文里，AI 引用时间点时请使用 `[MM:SS]` / `[H:MM:SS]`；回复会自动提取为可点击跳转的时间条。
- 请求失败（401/403/429/超时等）会显示错误；不要在这些情况下编造回答。

## 隐私

- 对话会发送给所选模型服务商。发送内容包括系统提示词、最近对话、工具调用参数与结果，以及（开启视觉且附带时）视频画面帧。
- API Key 保存在钥匙串；对话保存在本机 `Application Support/PiliAgent` 下，不会同步到云端；可在 Agent 设置里清空。
- 工具调用可能把用户请求中的内容（如 BV 号、关键词、评论、弹幕文本）发送给 B 站接口；这是功能所需。

## 源码依据

`Sources/PiliNative/Agent/AgentConfig.swift`、`Agent/AgentRunner.swift`、`Agent/AgentLLMClient.swift`、`Agent/AgentModels.swift`、`Agent/AgentChatView.swift`、`Agent/AgentSettingsView.swift`、`Agent/AgentTools.swift`、`Agent/AgentAppTools.swift`、`Agent/AgentAppSettings.swift`、`Agent/AgentAppBridge.swift`、`Agent/AgentVideoContext.swift`。
