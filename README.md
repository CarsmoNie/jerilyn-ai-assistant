# 小助 XiaoZhu

给自己用的 iPhone 私人 AI 助理。文字或语音下指令，App 本地用规则解析意图，再调对应能力：查天气、算路线、记日程、找攻略。

不上架 App Store，只装在自己的手机上。另有功能对等的网页版，用于快速验功能。

## 现在能做什么

| 能力 | 数据来源 | 说明 |
| --- | --- | --- |
| 天气 | Open-Meteo | 今天/明天/后天，含逐日降水概率与穿衣提示 |
| 路线 | 高德 Web 服务 API | 驾车、公交、步行、骑行四种方式**并发算**，卡片并排比较耗时/距离/票价/过路费，可一键跳高德看实时路况 |
| 日程 | EventKit | 新建日程（自动加提前 10 分钟提醒）、按天查询 |
| 找攻略 | 第三方 MCP 服务 | 走标准 MCP 协议，服务地址和 Token 在设置页里填 |

典型指令：

- 「明天广州天气」「这里会下雨吗」
- 「明天早上去太古汇的路线」「从体育西路到正佳广场怎么走」
- 「明天下午三点提醒我开会」「今天有什么安排」
- 「太古汇附近有什么好吃的探店帖」

## 目录

```
XiaoZhu.xcodeproj/          手写工程（objectVersion 56）
XiaoZhu/
  XiaoZhuApp.swift          @main 入口
  ContentView.swift         对话界面、卡片、总超时、回车即发送
  IntentRouter.swift        纯规则意图解析（正则 + 中文时间解析）
  Models.swift              数据模型、AssistantCard、RouteComparison
  WeatherTool.swift         Open-Meteo
  RouteTool.swift           高德 v5 接口 + WGS-84→GCJ-02 转换 + 高德跳转 URL
  CalendarTool.swift        EventKit 读写
  LocationProvider.swift    定位：预热授权、权限/定位分开计时、缓存复用
  CredentialsStore.swift    钥匙串 + UserDefaults 双轨持久化
  MCPClient.swift           Streamable HTTP：initialize / tools/list / tools/call，含 SSE 解析与地址清洗
  GuideTool.swift           挑选 MCP 搜索工具、按 inputSchema 填参、递归抽笔记
  SettingsView.swift        设置页：高德 Key、MCP 列表、测试连接、从磁盘重读
  Info.plist                权限文案与 AMapKey=$(AMAP_KEY)
  Secrets.example.xcconfig  高德 Key 模板
```

## 配置

高德 Key 需要「Web服务」类型。两种填法，任选其一：

1. 复制 `XiaoZhu/Secrets.example.xcconfig` 为 `XiaoZhu/Secrets.xcconfig`，填 `AMAP_KEY = 你的Key`（该文件已在 `.gitignore` 里，不会进仓库）；
2. 直接装到手机后在 App 右上角齿轮里填，存在系统钥匙串，优先级高于编译期注入。

MCP 服务同样在设置页加：名称、地址、Token。「测试连接」只跑一遍握手和工具列表，不写盘；「保存到列表」才落盘。

## 构建与装机

```bash
cd XiaoZhu
xcodebuild -project XiaoZhu.xcodeproj -scheme XiaoZhu -configuration Debug \
  -destination 'id=<设备 UDID>' build

xcrun devicectl device install app --device <设备 UDID> <XiaoZhu.app 路径>
xcrun devicectl device process launch --device <设备 UDID> --terminate-existing com.jerilyn.xiaozhu
```

Bundle ID `com.jerilyn.xiaozhu`，iOS 17.0+，仅 iPhone。签名用个人开发者团队，免费账号的证书 7 天过期，到期重新构建安装即可。

## 实现上的几个注意点

- 高德坐标一律 GCJ-02，手机定位给的是 WGS-84，不转换会整体偏几百米，`CoordinateConverter` 负责这一步。
- 高德 v5 的耗时在 `path.cost.duration`，公交在 `transits[].segments[].bus.buslines[]`，字段层级和 v3 不一样。
- 路线整条指令有 45 秒总超时；定位权限与定位结果分开计时（90s / 20s），避免气泡一直停在「正在处理…」。
- 多行输入框的回车默认是换行、`onSubmit` 不触发，所以监听文本末尾换行符直接发送，键盘上方另加「发送」按钮。
- 设置页里 Form 同一行放多个按钮会串点（点测试连接却触发旁边的按钮），因此三个按钮各占一行并统一 `.buttonStyle(.borderless)`。

## 已知限制

- 「找攻略」依赖你配的 MCP 服务能力。部分服务只提供 `digest_url`（把小红书/抖音链接转文字），不支持关键词搜索，这类服务下会明确提示不能搜索。
- 第三方 App 的界面无法被操控，只能用它开放的 URL Scheme / Universal Link 跳转。代订机票火车票、自动抢票这类需求没做，12306 也没有第三方售票接口。
- AppIcon 的 PNG 只在本地，仓库里是空的，桌面图标会是占位图，不影响运行。

## 网页版

功能与 App 一致的单文件 HTML，用来快速验证交互和接口，线上地址：

https://4mq9rvzep0sab.doubao.link/app/app_17kt16hyte7

高德接口允许跨域（`Access-Control-Allow-Origin: *`），网页版直接在前端调 `restapi.amap.com`。