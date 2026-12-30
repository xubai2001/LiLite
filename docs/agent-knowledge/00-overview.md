# 轻哩 LiLite 概览

## 它是什么

轻哩（LiLite，包名 PiliNative）是 iPhone / iPad 上的哔哩哔哩第三方客户端，用 SwiftUI 和 UIKit 编写。它与哔哩哔哩官方没有任何关联；视频、图片、弹幕、评论、专栏等内容的版权归原作者及哔哩哔哩所有。本项目仅供学习交流，使用风险自负。

- 显示名：轻哩
- Bundle ID：com.liuliuya.PiliNative
- 当前源码版本：1.0.26（Build 43）
- URL Scheme：`piliplus`、`bilibili`
- 许可：PolyForm Noncommercial 1.0.0；第三方组件沿用各自许可
- 公开源码快照与 TestFlight / 发布版的进度可能不同，设备上的实际功能以当前安装的版本为准
- macOS 版在独立仓库 LiLite-Mac，不在本仓库

## 运行平台与版本

- 当前源码部署目标为 iOS 26.0（`LiLite.xcodeproj` 的 `IPHONEOS_DEPLOYMENT_TARGET`、`Package.swift` 的 platforms）。
- README 徽章仍写 iOS 17+，与上述配置不一致；回答兼容性时说明“以当前源码配置和实际安装包为准”，不要自行断言支持 iOS 17。
- 主程序面向设备 arm64；模拟器使用单独的模拟器构建。

## 技术底座

- 点播双播放内核：mpv（默认）与 AVPlayer，设置 key 为 `player.engine`。
- 媒体库：FFmpeg 9.0.2、dav1d 1.5.4、libass；点播支持 DASH，视频编码覆盖 H.264 / HEVC / AV1 / VP9（取决于设备与片源），支持硬件/软件解码和 Anime4K 超分辨率（Beta）。
- 直播：HLS / FLV 流、直播弹幕、醒目留言（Super Chat）。
- 投屏：DLNA / UPnP（SSDP / Bonjour 发现）与 AirPlay。
- 存储：本地离线缓存、设置导出/恢复（JSON）、WebDAV 备份、本机数据包（可加密）、图片缓存。
- 第三方组件及其许可在「设置 › 关于 › 开源许可」中查看。

## 主要功能

| 领域 | 能力 |
| --- | --- |
| 浏览 | 首页推荐、热门、排行、分区、搜索（热搜/猜你想搜/历史/筛选）、番剧与影视（更新日历、追番/追剧、影评）、直播、专栏/图文、课程、音乐、赛事 |
| 播放 | 双内核、画质/音质/编码选择、倍速、字幕、弹幕、手势、全屏、画中画、后台播放、定时关闭、听视频（纯音频队列）、DLNA/AirPlay 投屏、空降助手跳过广告、官方 AI 视频总结（仅当 B 站返回时显示） |
| 弹幕 | 实时弹幕、样式自定义、关键词/正则/发送者/类型/权重屏蔽、合并重复、发送弹幕、弹幕列表、点按互动 |
| 互动 | 点赞、投币、收藏、分享、评论与楼中楼、发表评论、动态流/发布动态/投票/话题、私信、通知、关注/粉丝、拉黑 |
| 资料库 | 观看历史、收藏夹、稍后再看、订阅、离线缓存、听视频队列 |
| 账号 | 密码/短信/扫码/Cookie/网页登录、多账号、账号用途分配、登录设备与空间隐私、大会员经验自动领取 |
| 外观 | 浅色/深色/跟随系统、纯黑背景、主题颜色与配色风格、自定义字体、界面缩放、120Hz、导航布局、动画与触感 |
| AI Agent | 内置多工具 Agent，可修改应用设置、跳转页面、控制播放器、检索 B 站内容并执行部分写操作 |

## 页面结构与入口

- 底部主栏目：首页、动态、我的。可在「导航布局」中排序或增删（搜索固定在首页顶部的搜索入口，不占主栏目）。源码默认顺序为首页、动态、我的。
- 首页频道：直播、推荐、热门、分区、番剧、影视，可排序和隐藏。
- 「我的」页：观看记录固定在快捷入口下方的第一组，其余分组可在导航布局中调整；默认还包含收藏入口。
- 设置入口：从「我的」或首页头像进入；设置首页顶部有搜索框，可按名称/关键词查找设置。

关键入口：

- 全局 AI Agent：开启「设置 › 导航与手势 › 在『我的』显示 Agent 模式」后出现在「我的」；开启「长按底栏打开 Agent」后可长按底部导航栏打开。
- 视频 AI 助手：视频播放/详情页工具栏的 `sparkles`（AI 助手）按钮，打开时自动绑定当前视频上下文。
- AI Agent 设置：`设置 › AI Agent 助手`。

## 与官方/上游的区别

- 这是第三方客户端，不保证与官方功能、接口、页面一致。
- 当前公开源码快照包含内置 AI Agent，但未包含插件运行时和主题商店的实现；仓库里的 `docs/plugins.md`、`docs/themes.md` 描述了这两项功能，设备是否具备应以实际安装包的设置页为准。
- 判断某项功能是否存在，优先看实际 UI 以及 `list_app_settings` 的返回；不要从 README 或其他版本说明直接推断。

## 源码依据

`README.md`、`Resources/Info.plist`、`Package.swift`、`LiLite.xcodeproj/project.pbxproj`、`Sources/PiliNative/Settings/Settings.swift`、`Sources/PiliNative/Settings/SettingsCategories.swift`、`Sources/PiliNative/Settings/NavigationRules.swift`、`Sources/PiliNative/Agent/AgentRunner.swift`。
