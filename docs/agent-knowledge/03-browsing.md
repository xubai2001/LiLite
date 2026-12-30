# 浏览、发现与搜索

## 首页与推荐

- 首页顶部是搜索入口；频道包括直播、推荐、热门、分区、番剧、影视，可在「导航布局」里排序/隐藏。
- 推荐来源：移动端推荐流（`feed.mobile=true`，默认）或网页端（false）。
- 「下拉刷新保留上次推荐内容」开启时，刷新后保留上一次的推荐，「换一批」出现在新推荐和上次推荐之间（`feed.keepPrevious`）。
- 推荐卡片布局：单列/双列、无边框、封面比例（4:3 / 16:10 / 16:9）、是否显示发布日期，以及首页首个推荐是否用大卡片（`feed.singleColumn`、`feed.borderlessCard`、`feed.coverAspect`、`feed.showDate`、`feed.featuredFirst`）。
- 推荐过滤（设置 › 首页与推荐 › 推荐过滤）：
  - 最短时长（`rec.minimumSeconds`）、最大发布天数（`rec.maxAgeDays`，0=不限）、最低播放量（`rec.minimumViews`）、最低点赞率（`rec.minimumLikePercent`）；
  - 标题关键词/正则（`rec.titlePattern`）、分区关键词/正则（`rec.zonePattern`）；
  - 不显示竖屏视频（`rec.hidePortrait`）、豁免已关注 UP 主（`rec.exemptFollowed`，发布时间限制仍生效）；
  - 同时筛选相关视频、本机屏蔽的 UP 主是手动项，不在 AI 设置 key 里。
- 过滤只影响本机展示，不改变 B 站服务端数据；过滤后列表可能留白或继续加载下一页。
- 推荐的发布时间是按投稿时间估算，可能略早（设置页说明）。
- 热门页可显示榜单快捷入口（`feed.hotEntrances`）；榜单包含排行榜、每周必看、入站必刷等（以页面为准）。

## 搜索

- 搜索框支持输入关键词或粘贴链接；也可以直接打开 BV/av 号、视频链接。
- 搜索页顶部是搜索框；下方依次是搜索历史、热搜、猜你想搜；输入时给出搜索联想。
- 搜索设置：显示默认词（`search.defaultWord`）、显示热搜（`search.hot`）、显示猜你想搜（`search.picks`）、输入时显示建议（`search.suggest`）、保存搜索历史（`search.save`）。
- 搜索历史支持从文件导入/导出、从剪贴板导入、清空；AI 的 `clear_app_cache` 也可以只清空搜索历史。
- 结果分区（源码 `SearchDomain`）：综合、番剧、影视、直播间、用户、专栏。视频结果在「综合」里；设置筛选后综合会按视频搜索显示。
- 视频搜索筛选包括排序（综合 / 最多播放 / 最新发布 / 最多弹幕 / 最多收藏）、时长、分区、发布时间等；番剧/影视/用户等也有各自的筛选（用户类型、其他筛选）。具体筛选项以实现 UI 为准。
- 热搜来自 B 站接口；如果热搜接口不可用，页面会提示，不能把猜测当成热搜内容。

## 番剧与影视

- 番剧/影视首页有推荐、索引、更新日历、追番/追剧列表；更新日历可用 `discovery.pgcTimeline` 开关。
- 番剧详情含简介、演职员/相关、剧集列表、影评、评论、订阅/追番，剧集支持播放、切换和缓存。
- 剧集播放支持字幕、弹幕、画质、全屏、缓存，以及番剧片头片尾跳过（`play.episodeSkip`：跳过一次 / 总是跳过 / 手动跳过 / 仅显示 / 关闭）。
- 部分内容需要登录、会员或地区/版权权限；无法播放时根据接口报错说明，不要编造“已解锁”。

## 课程

- 课程详情有课程信息、课时列表、所属作品/全部选集；课时支持试看、播放、弹幕、字幕、缓存本集等。
- 付费/权限受限的课时会显示不可播放或试看提示；不要承诺绕过权限。

## 直播

- 直播入口包括直播广场、分区、推荐直播间、关注直播、直播搜索；直播间页含主播信息、房间信息、清晰度/线路、弹幕/互动、醒目留言（Super Chat）、粉丝勋章、定时停止、分享、举报、投屏等入口。
- 直播支持 HLS / FLV；直播清晰度、直播 CDN、醒目留言样式等大多属于手动设置（见「07-faq-limits」）。
- 直播的“只播放音频”模式可在房间内切换；直播弹幕和互动可能需要登录。
- 房间互动受账号权限和 B 站接口限制；不要声称能送礼、上舰等未在工具/UI 中出现的能力。

## 专栏 / 图文 / 其他发现入口

- 应用内有专栏/图文阅读、图文收藏与本地书架、音乐、赛事（赛程/回放/选手评分）等入口；部分能力依赖 B 站接口和账号权限。
- “打开链接”可将 B 站链接解析成对应的原生页面（视频、空间、动态、专栏、直播间等）；无法解析的链接会给出失败提示。
- 上述入口如无法从工具直接操作，可先 `navigate_app` 到相应页面，再让用户手动完成，或说明当前工具不支持。

## 源码依据

`Sources/PiliNative/Settings/RecommendationSettings.swift`、`Discover/SearchView.swift`、`Discover/DiscoveryContracts.swift`、`Discover/SearchFilters.swift`、`Discover/PGCHome.swift`、`Discover/Seasons.swift`、`Discover/Rankings.swift`、`Discover/MoreSearch.swift`、`Live/LiveViews.swift`、`Live/SuperChatViews.swift`、`Settings/SettingsCategories.swift`。
