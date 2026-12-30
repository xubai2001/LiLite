# 互动、社区与消息

## 视频互动

- 详情页/播放页支持点赞、投币、收藏、分享；收藏可以选择收藏夹；投币可选 1 或 2 个硬币，开启 `detail.coinLike` 时投币同时点赞。
- 一键三连（点赞 + 投币 + 收藏）与批量操作由 AI 工具提供，写入前会按权限模式生成确认计划；其中投币、评论、弹幕等操作通常不可撤销，点赞/收藏/稍后再看/关注等部分操作支持撤销。
- 分享：可复制链接/标题，保存图片卡片等（以页面为准）；AI 目前没有专门的“分享”工具，只能导航到页面让用户操作。
- AI 相关工具：`like_video`（点赞/取消）、`coin_video`（投币）、`triple_like_video`（三连）、`manage_favorite`（加入/移出收藏夹）、`create_favorite_folder`（新建收藏夹）、`get_favorite_folders`（查收藏夹/内容）。

## 评论与楼中楼

- 评论区支持主评论与楼中楼、按最新/最热排序、置顶/精选、折叠评论、查看相关回复、评论详情、表情、图片（最多 9 张，部分评论区不支持发图）、@ 用户、翻译/查看原文、分享、举报、删除自己的评论。
- 评论设置（「设置 › 内容与评论 › 评论设置」）：
  - 评论字号缩放（`reply.fontScale`，0.75–1.6）；
  - 主评论/楼中楼默认排序；进入视频默认展示评论区；侧滑返回；滚动时隐藏发评按钮；评论关键词搜索（长按评论里的关键词直接搜索）；显示头像挂件和装扮卡；点按预览正文表情；
  - 评论过滤：屏蔽带货评论（`reply.filterGoods`）、屏蔽只包含 @ 的评论（`reply.filterMentionsOnly`）、屏蔽复制视频简介的评论（`reply.filterDuplicateIntro`）、屏蔽提及人数阈值（手动项）、关键词/正则屏蔽（`reply.filterPattern`）；
  - 手动项：折叠行数、番剧评论、视频详情默认显示评论等。
- 评论过滤规则会应用到顶层评论和楼中楼（源码）；过滤后保留服务端分页，置顶回复先合并去重再过滤。
- AI 工具：`get_video_comments`（按热/时间读取，或读取指定 BV）、`post_comment`（发表评论/回复；发送前会展示完整文案确认）。
- 评论区可能有广告/带货/刷屏内容；过滤是本地展示过滤，不代表 B 站服务端删除了内容。
- 在评论中插入视频/专栏/图片等富文本内容时，界面会进行确认和校验；不要承诺任意内容都能发送。

## 弹幕互动

- 弹幕发送、样式、屏蔽、点按互动见「04-playback」。
- AI 工具：`send_danmaku`（文本，支持可选时间点、滚动/顶部/底部）、`get_video_danmaku`（读取）。
- 弹幕/评论属于 B 站写操作，未登录、受限、被风控、过于频繁时可能失败；失败时如实告知。

## 动态（关注流）

- 动态页有分类（全部、视频、番剧、专栏等，具体以 `FeedScope` 为准）；可切换 UP 主面板、默认分类、瀑布流/双列、显示全部已关注 UP 主、展开正在直播的 UP 主、互动摘要、动态详情操作栏、争议信息、隐藏带货动态。
- 动态过滤相关 key：`social.defaultFeed`、`social.waterfall`、`social.interaction`、`social.allFollowed`、`social.expandLive`、`social.hideGoods`、`social.dynamicRegex`。
- 手动项：UP 主面板位置、争议信息、操作栏、发布后检查评论/动态公开可见性、动态正则等（部分不在 AI 设置表）。
- 发布动态：支持文字、图片（最多 9 张）、投票、话题、@ 用户、直播预约、定时发布（6 分钟后到 7 天内）、转发（可同时评论）、草稿保存/恢复。定时发布和带图发布依赖账号权限和接口。
- 动态详情：可浏览正文/图文、点赞/转发/评论、查看点赞/转发名单、打开话题、举报；对不实/不适内容可举报。
- AI 工具：`get_dynamics_feed`（读取关注动态或指定 UP 主空间动态）。AI 目前没有“发布动态”“转发”“投票”“私信”的工具，相关需求只能引导用户到页面手动操作。

## 私信与消息中心

- 消息入口在「我的/首页消息」相关入口；消息中心聚合回复、@、点赞、私信等（源码说明：“回复、@、点赞和私信都会出现在这里”）。
- 支持私信会话、未读、置顶、免打扰、标为已读、删除会话、举报消息、撤回自己发送的消息等；具体可用性受账号权限与接口限制。
- 通知设置：角标样式（`badge.dynamicMode`、`badge.messageMode`）、哪些消息计入未读（手动）、定时检查更新（`badge.periodic`、`badge.minutes`）、隐藏「收到的赞」（`inbox.hideLikes`）。
- AI 目前没有读取/发送私信、读取通知列表的工具；只能导航到消息中心或说明需要手动查看。

## UP 主空间与关系

- 空间包含头像/资料、投稿/视频、动态、合集/系列、收藏、小店、大航海、充电排行等入口（以页面为准）；部分分区可配置（`creator.shop` 控制是否显示小店）。
- 关系操作：关注、取关、拉黑、取消拉黑；关注/粉丝列表支持搜索；共同关注/我关注的人也关注 TA 等。
- AI 工具：`get_up_videos`、`get_user_relations`、`manage_follow`；`get_user_relations` 支持查看当前账号的关注/粉丝列表。
- 黑名单：设置/入口里可管理屏蔽的 UP 主，支持本机黑名单的导入/导出（JSON、文件、剪贴板）；被屏蔽的 UP 主不会出现在推荐和热门中。
- 空间隐私：可设置空间可见性、隐藏关注/粉丝/收藏/硬币记录等；需在「空间设置」中手动修改，AI 设置表没有这些 key。

## 账号写入的边界

- 未登录或目标内容权限不足时，写操作会失败；权限模式只会控制“是否先确认”，不会绕过权限或风控。
- 发出评论/弹幕后，即使随后删除，也不保证服务端可完全撤回；不要承诺“已撤回”除非有工具返回成功。
- 部分工具（如投币、一键三连、发评论、发弹幕、删除历史）不可撤销；确认卡片会提示其影响。

## 源码依据

`Sources/PiliNative/Settings/ReplyFilterPanel.swift`、`Social/Discussion.swift`、`Social/ReplyTools.swift`、`Social/DynamicFeed.swift`、`Social/FeedDirectory.swift`、`Social/Compose.swift`、`Social/DynamicComposerKit.swift`、`Social/Inbox.swift`、`Social/IMSessions.swift`、`Social/IMConversationSettings.swift`、`Social/BlacklistManagement.swift`、`Social/CreatorSpace.swift`、`Social/UnreadIndicators.swift`、`Agent/AgentTools.swift`、`Agent/AgentAppTools.swift`。
