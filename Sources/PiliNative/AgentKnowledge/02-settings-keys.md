# AI 可调设置项 key 全表

以下是内置 AI 的设置工具（`update_app_settings` / `reset_app_settings`）能够读写的全部设置项，共 157 项，按工具分类列出。

使用规则：

- 修改设置前先用 `list_app_settings` 查询当前值、默认值和允许值；本表只列 key 与名称，不保证包含所有取值说明。
- `update_app_settings` 支持一次传多个 `{ key, value }`；布尔值传 true/false，数字传 number，字符串传 string。枚举项可传数字 ID 或带说明的中文名称，具体以 `list_app_settings` 的“允许值”为准。
- 除了精确 key，也可以传设置项的中文名称（标题精确匹配）作为 key；但优先使用下面的英文 key，避免歧义。
- 修改后会实时生效，并在对话中生成可撤销的设置变更卡片。未知 key 会失败，不要编造 key。
- 不是所有 UI 设置都在这里；字体、字幕样式、接口代理、WebDAV、空降节点、导航布局、账号用途等仍需手动设置（见「07-faq-limits」）。

## 外观与主题（9 项）

| key | 名称 |
| --- | --- |
| `appearance` | 外观模式 |
| `appearance.pureBlack` | 深色模式纯黑背景 |
| `appearance.systemTint` | 跟随系统强调色 |
| `appearance.seed` | 主题颜色 |
| `appearance.palette` | 配色风格 |
| `images.nightDim` | 深色模式调暗网络图片 |
| `ui.toastOpacity` | 提示不透明度 |
| `appearance.decorate` | 显示头像挂件与装扮卡 |
| `detail.dark` | 视频详情页使用深色外观 |

## 导航与动效（17 项）

| key | 名称 |
| --- | --- |
| `navigation.collapseBottom` | 滚动时收起底部导航栏 |
| `navigation.collapseTop` | 滚动时收起首页搜索栏 |
| `navigation.sidebar` | 宽屏改用侧边栏 |
| `navigation.directBack` | 返回键直接回默认页 |
| `navigation.launch` | 默认启动栏目 |
| `display.force120` | 强制 120Hz 高刷新率 |
| `layout.pageMotion` | 页面过渡动画 |
| `layout.cardZoomEnabled` | 卡片一镜到底展开动效 |
| `layout.cardZoomStyle` | 视频卡片一镜到底缩放方式 |
| `layout.interfaceScale` | 界面缩放比例 |
| `ui.haptics` | 触感反馈（震动） |
| `ui.tabHaptics` | 切换导航栏时震动 |
| `ui.topBarGradientBlur` | 顶栏渐变模糊 |
| `agent.showInProfile` | 在「我的」显示 Agent 模式 |
| `agent.longPressTabBar` | 长按底栏打开 Agent |
| `layout.horizontal` | 使用横屏布局 |
| `layout.verticalMedia` | 扩大竖屏视频画面 |

## 播放与音画（28 项）

| key | 名称 |
| --- | --- |
| `player.engine` | 播放器内核 |
| `play.rate` | 默认播放倍速 |
| `play.remember` | 记住播放进度 |
| `play.onEntry` | 进入详情页自动播放 |
| `play.background` | 进入后台继续播放 |
| `play.autoPiP` | 切后台自动进入画中画 |
| `play.pauseWhenBackground` | 切到后台时暂停视频 |
| `play.systemMedia` | 锁屏与控制中心播放控件 |
| `play.continuePart` | 提示续播上次观看的分P |
| `play.reverseFirst` | 分P/合集倒序后从首集播放 |
| `play.temporaryPreferences` | 播放器调整仅用于本次播放 |
| `play.preinitialize` | 提前载入播放器 |
| `play.guestPublicHD` | 游客免登录优先 1080P |
| `play.repeat` | 播完行为（连播/循环） |
| `play.gravity` | 默认画面比例与填充 |
| `play.episodeSkip` | 番剧片头片尾跳过方式 |
| `media.wifiVideo` | Wi-Fi 默认视频画质 |
| `media.cellVideo` | 移动网络默认视频画质 |
| `media.wifiAudio` | Wi-Fi 默认音质 |
| `media.cellAudio` | 移动网络默认音质 |
| `decoder.hardware` | 使用硬件解码 |
| `audio.gainPercent` | 播放器音量增益 |
| `player.upscale` | 番剧与国创超分辨率 |
| `caption.preference` | 默认字幕偏好 |
| `play.subtitleSize` | 字幕字号 |
| `player.bottomProgress` | 底部常驻进度条 |
| `player.edgeToEdge` | 播放画面延伸到屏幕边缘 |
| `player.shrink` | 双指捏合缩小画面 |

## 详情与手势（24 项）

| key | 名称 |
| --- | --- |
| `detail.summary` | 详情页显示 AI 视频总结 |
| `detail.chapters` | 详情页显示视频章节 |
| `detail.related` | 详情页显示相关推荐 |
| `detail.replies` | 详情页显示评论入口 |
| `detail.online` | 显示正在观看人数 |
| `detail.argue` | 显示视频争议提示 |
| `detail.expandIntro` | 默认展开视频简介 |
| `detail.coinLike` | 投币时同时点赞 |
| `detail.quickFav` | 开启快速收藏 |
| `player.seekPreview` | 拖动进度条预览缩略图 |
| `player.trend` | 显示高能进度条 |
| `player.quickDouble` | 双击左右快进快退 |
| `player.seekStep` | 双击快进/快退时长 |
| `player.slideLevels` | 上下滑动调节亮度与音量 |
| `player.doubleSpeed` | 长按使用当前倍速的两倍 |
| `player.holdSpeed` | 长按固定倍速 |
| `theater.autoEnter` | 开始播放时自动进入全屏 |
| `theater.autoExit` | 播完自动退出全屏 |
| `theater.swipe` | 上下滑动切换全屏 |
| `theater.reverseSwipe` | 反转全屏滑动手势方向 |
| `theater.battery` | 全屏显示电量 |
| `theater.actionBar` | 全屏显示点赞投币收藏 |
| `theater.lockButton` | 全屏显示锁定按钮 |
| `theater.captureButton` | 全屏显示截图按钮 |

## 空降助手（5 项）

| key | 名称 |
| --- | --- |
| `sponsor.enabled` | 启用空降助手（自动跳过广告/赞助） |
| `sponsor.autoFailover` | 空降节点失败自动跳过并切换 |
| `sponsor.auto` | 自动跳过赞助片段 |
| `sponsor.toast` | 空降跳过时显示提示 |
| `sponsor.minimum` | 最短自动跳过时长（秒） |

## 弹幕（17 项）

| key | 名称 |
| --- | --- |
| `video.danmaku.enabled` | 默认显示弹幕 |
| `dm.tap` | 点按弹幕时悬停操作 |
| `dm.quietPiP` | 画中画时屏蔽弹幕 |
| `dm.opacity` | 弹幕不透明度 |
| `dm.area` | 滚动弹幕显示区域比例 |
| `dm.fontSize` | 内嵌弹幕字号 |
| `dm.fullFontSize` | 全屏弹幕字号 |
| `dm.blocked` | 弹幕屏蔽关键词（换行分隔） |
| `dm.hideScroll` | 屏蔽滚动弹幕 |
| `dm.hideTop` | 屏蔽顶部弹幕 |
| `dm.hideBottom` | 屏蔽底部弹幕 |
| `dm.hideSpecial` | 屏蔽高级/特殊弹幕 |
| `dm.monochrome` | 仅显示白色弹幕（屏蔽彩色） |
| `dm.merge` | 合并重复刷屏弹幕 |
| `dm.dense` | 允许海量密集弹幕 |
| `dm.duration` | 滚动弹幕停留时长（秒，越大越慢） |
| `dm.minimumWeight` | 弹幕智能云屏蔽等级 |

## 内容与过滤（18 项）

| key | 名称 |
| --- | --- |
| `feed.singleColumn` | 首页单列模式 |
| `feed.borderlessCard` | 无边框视频卡片 |
| `feed.coverAspect` | 首页卡片封面比例 |
| `feed.showDate` | 卡片显示发布日期 |
| `feed.mobile` | 首页使用移动端推荐流 |
| `feed.keepPrevious` | 下拉刷新保留上次推荐内容 |
| `feed.featuredFirst` | 首页首个推荐使用大卡片 |
| `feed.hotEntrances` | 热门页显示榜单快捷入口 |
| `rec.minimumSeconds` | 推荐视频最短时长过滤 |
| `rec.maxAgeDays` | 推荐视频最大发布天数（0=不限） |
| `rec.minimumViews` | 推荐视频最低播放量过滤 |
| `rec.minimumLikePercent` | 推荐视频最低点赞率过滤 |
| `rec.hidePortrait` | 首页推荐不显示竖屏视频 |
| `rec.titlePattern` | 屏蔽推荐标题关键词/正则 |
| `rec.zonePattern` | 屏蔽推荐分区关键词/正则 |
| `rec.exemptFollowed` | 推荐过滤豁免已关注 UP 主 |
| `discovery.pgcTimeline` | 番剧首页显示更新日历 |
| `creator.shop` | UP 主空间显示小店 |

## 评论与动态（17 项）

| key | 名称 |
| --- | --- |
| `reply.fontScale` | 评论字号缩放 |
| `reply.mainSort` | 评论区默认排序 |
| `reply.openFirst` | 进入视频默认展示评论区 |
| `reply.edgeDismiss` | 评论页支持侧滑返回 |
| `reply.composerAutoHide` | 滚动评论时隐藏发评按钮 |
| `reply.wordSearch` | 显示评论区关键词蓝字搜索 |
| `reply.filterGoods` | 屏蔽带货/广告评论 |
| `reply.filterMentionsOnly` | 屏蔽只包含 @ 的评论 |
| `reply.filterDuplicateIntro` | 屏蔽复制视频简介的评论 |
| `reply.filterPattern` | 评论屏蔽关键词/正则 |
| `social.defaultFeed` | 动态页默认分类 |
| `social.hideGoods` | 隐藏动态中的带货推广 |
| `social.waterfall` | 动态使用双列瀑布流 |
| `social.interaction` | 动态卡片显示互动摘要 |
| `social.allFollowed` | 动态页显示全部已关注 UP 主 |
| `social.expandLive` | 动态页展开正在直播的 UP 主 |
| `social.dynamicRegex` | 动态屏蔽正则表达式 |

## 搜索与提醒（11 项）

| key | 名称 |
| --- | --- |
| `search.defaultWord` | 显示搜索框默认词 |
| `search.hot` | 显示热搜榜 |
| `search.picks` | 显示猜你想搜 |
| `search.suggest` | 输入时显示搜索建议 |
| `search.save` | 保存搜索历史记录 |
| `badge.dynamicMode` | 动态未读角标样式 |
| `badge.messageMode` | 消息未读角标样式 |
| `badge.periodic` | 定时检查动态未读更新 |
| `badge.minutes` | 未读检查间隔 |
| `inbox.hideLikes` | 隐藏「收到的赞」提醒 |
| `vip.autoExperience` | 每日自动领取大会员经验 |

## 网络与系统（11 项）

| key | 名称 |
| --- | --- |
| `images.quality` | 缩略图图片质量 |
| `images.previewQuality` | 大图预览质量 |
| `images.live` | 以动态形式预览实况照片 |
| `images.silentSave` | 保存图片时隐藏进度弹窗 |
| `live.medal` | 直播间显示粉丝勋章 |
| `live.paidFullscreen` | 全屏直播显示醒目留言 |
| `web.external` | 网页链接默认用外部浏览器打开 |
| `network.negotiateHTTP2` | 启用 HTTP/2 协议 |
| `vod.speedTest` | 选线页面进入时自动测速 |
| `vod.independentAudio` | 音频单独选线（解决部分无声） |
| `updates.automatic` | 启动时自动检查新版本 |

## 常用意图速查

| 用户意图 | 优先使用的 key |
| --- | --- |
| 深色 / 纯黑 | `appearance`（dark）、`appearance.pureBlack`（true） |
| 换主题色 / 配色 | `appearance.seed`、`appearance.systemTint`、`appearance.palette` |
| 120Hz / 高刷 | `display.force120` |
| 默认倍速 / 播放内核 | `play.rate`、`player.engine` |
| 默认画质 / 音质 | `media.wifiVideo`、`media.cellVideo`、`media.wifiAudio`、`media.cellAudio` |
| 后台播放 / 画中画 | `play.background`、`play.autoPiP`、`play.pauseWhenBackground`、`play.systemMedia` |
| 跳过广告（空降助手） | `sponsor.enabled`、`sponsor.auto`、`sponsor.minimum` |
| 弹幕开关 / 透明度 / 区域 | `video.danmaku.enabled`、`dm.opacity`、`dm.area` |
| 弹幕屏蔽词 | `dm.blocked`（换行分隔） |
| 首页推荐过滤 | `rec.minimumSeconds`、`rec.maxAgeDays`、`rec.minimumViews`、`rec.minimumLikePercent`、`rec.titlePattern`、`rec.hidePortrait` |
| 评论过滤 | `reply.filterGoods`、`reply.filterMentionsOnly`、`reply.filterDuplicateIntro`、`reply.filterPattern` |
| 动态过滤 | `social.hideGoods`、`social.dynamicRegex`、`social.waterfall` |
| Agent 入口 | `agent.showInProfile`、`agent.longPressTabBar` |

## 源码依据

`Sources/PiliNative/Agent/AgentAppSettings.swift`（`buildAllDescriptors()` 及 11 个分类构造函数）。
