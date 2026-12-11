# 小助 · iPhone 私人助理（第一阶段）

一个只给自己用、直接装在自己 iPhone 上的语音助手 App。这一版只做三件事：**查天气、算路线、记日程**，但三件事都做到了能真正用起来的程度——语音说一句就出结果卡片，日程会直接写进系统日历。

---

## 一、它能听懂什么

| 工具 | 示例说法 |
| --- | --- |
| 天气 | 明天广州天气 / 后天深圳气温多少 / 这里会下雨吗 / 要不要带伞 |
| 路线 | 从太古汇到正佳广场怎么走 / 走过去到天河城要多久 / 坐地铁从太古汇到珠江新城 / 去白云机场怎么走 |
| 日程（写入） | 明天下午三点提醒我开会 / 周五上午十点半在珠江新城开会 / 今晚八点提醒我打电话给妈妈 |
| 日程（查询） | 今天有什么安排 / 帮我看看这周日程 |

说「我」或「这里」表示当前位置。时间支持：今天 / 明天 / 后天 / 大后天 / 周X / 下周X / 上午下午晚上 / 三点半 / 15:30 等中文说法。

---

## 二、为什么一个 Key 都不用申请

四个能力全部走系统自带或公开接口，装上就能跑：

- **天气**：Open-Meteo 公开接口（城市名 → 经纬度 → 当日与未来两天预报），免费、无需注册。
- **路线**：MapKit（`MKLocalSearch` 搜地点 + `MKDirections` 算路线），坐标在中国大陆由苹果地图自动处理，无需高德 Key。
- **日程**：EventKit，直接读写系统日历，写入时自动加提前 10 分钟提醒。
- **语音**：Speech 框架 + 麦克风，设备端识别优先（`requiresOnDeviceRecognition`），不支持时才走苹果服务器。

---

## 三、装到 iPhone 上（关键步骤）

### 第 0 步：先把 Xcode 升级到 26（必须先做）

开发机原本是 **Xcode 15.4（iOS 17.5 SDK）**，它的设备支持只到 iOS 16.4，装不进 iOS 17 以上的手机；而且它缺少 iOS 模拟器运行时，编译图标资源会报 `Failed to locate any simulator runtime`。

请到 App Store 搜索 **Xcode** 更新到 26.x（约 3–8 GB，需要留出磁盘空间）。升级后本工程可以直接编译，不需要改任何代码——代码用的是 iOS 17 的 API，在 iOS 26 上完全兼容。

### 第 1 步：打开工程

用 Xcode 的 File > Open 选 `XiaoZhu.xcodeproj`，或者命令行：

```bash
open "XiaoZhu.xcodeproj"
```

### 第 2 步：配置签名

1. 左侧点蓝色工程图标 → TARGETS 下的 **XiaoZhu** → **Signing & Capabilities**
2. **Team** 选你的 Apple ID（没有就点 Add Account 登录，免费的就行，不用买 99 美元开发者账号）
3. **Bundle Identifier** 改成全球唯一的值，例如 `com.jerilyn.xiaozhu2026`。默认的 `com.jerilyn.xiaozhu` 如果提示被占用，加个数字就行。

### 第 3 步：手机准备

1. iPhone 用数据线连 Mac，手机上点「信任此电脑」
2. iPhone 上打开：**设置 > 隐私与安全性 > 开发者模式**，打开后重启手机（这一步不做，Xcode 会报 "Developer Mode disabled"）

### 第 4 步：运行

1. Xcode 顶部设备栏选中你的 iPhone
2. 点左上角 ▶️（或 ⌘R）
3. 第一次会在手机上弹权限，**麦克风、语音识别、日历、定位全部选允许**——少一个对应功能就用不了

### 第 5 步：如果 App 打不开，提示“不受信任的开发者”

手机上：**设置 > 通用 > VPN 与设备管理 > 开发者 App > 你的 Apple ID > 信任**。

> 免费账号签的 App **7 天后会过期**，打不开了就重新连 Mac 跑一次 ⌘R。想一年不用管，就买个 99 美元的开发者账号。

---

## 四、代码结构

```
XiaoZhu/
├── XiaoZhu.xcodeproj
└── XiaoZhu/
    ├── XiaoZhuApp.swift        入口
    ├── ContentView.swift       聊天界面 + 三个结果卡片
    ├── Models.swift            消息、天气、路线、日程的数据结构
    ├── IntentRouter.swift      中文指令解析（规则匹配）+ 中文时间解析
    ├── SpeechRecognizer.swift  语音识别与麦克风管理
    ├── WeatherTool.swift       天气（Open-Meteo）
    ├── RouteTool.swift         路线（MapKit）
    ├── CalendarTool.swift      日程（EventKit）
    ├── LocationProvider.swift  一次性定位
    ├── Info.plist              权限说明文案
    └── Assets.xcassets         图标
```

### 想加第四个工具，改三个地方

1. `IntentRouter.swift` 的 `parse()` 里加一个判断分支和 `CommandKind` 枚举值；
2. 新建 `XxxTool.swift`，写一个 `static func` 返回结果；
3. `ContentView.reply(to:)` 里加 `case`，再在 `CardView` 里加对应的卡片视图。

### 关于图标文件

`AppIcon.appiconset/Contents.json` 已入库，但 8 个 PNG 本体是二进制，没随代码提交。装上图标只需在 GitHub 网页里拖一次：进入 `XiaoZhu/Assets.xcassets/AppIcon.appiconset/` → **Add file → Upload files** → 把本机这 8 个 PNG（`AppIcon.png`、`icon-40/58/60/80/87/120/180.png`）拖进去提交。

不补也不影响运行，只是桌面图标是空白的，构建时会有几条图标缺失的警告。

---

## 五、已知限制（先说清楚，别踩坑）

1. **公交地铁不算路**。苹果的 `MKDirections` 在中国大陆不提供 transit 算路，所以选「公交/地铁」时算的是驾车时间做参考，卡片上会明说，并给一个「在苹果地图中打开」按钮跳到真正的公交方案。
2. **意图解析是规则匹配，不是大模型**。说法太绕会退回帮助提示。好处是零成本、离线、响应快；等升级到 Xcode 26 后，可以接 Apple 的 Foundation Models 框架做自由表达理解（那一版才能真正“听懂人话”）。
3. **语音识别依赖网络**。中文设备端模型不一定可用，不可用时会走苹果服务器，断网就用不了语音，但打字一直可用。
4. **天气数据源是欧洲模型**，和国内 App 的体感数值会有细微差异，趋势判断没问题。
5. **地点搜索依赖 Apple Maps 的 POI 库**。像「太古汇」这类大商场能搜到，太偏的小店可能搜不到，换成更完整的名字即可。

---

## 六、构建验证说明

- 全部 Swift 源码已通过 `swiftc -typecheck`（iOS 17.0 target，零警告）。
- 完整 `.app` 构建在 Xcode 15.4 上会因为**缺少 iOS 模拟器运行时**卡在图标资源编译这一步，这是 Xcode 版本问题，不是代码问题；升级到 Xcode 26 后即可正常出包。

## 七、下一阶段可以加什么

1. **App Intents + Siri**：把三个能力注册成 App Intents，就能说「嘿 Siri，问小助明天天气」，不用打开 App。
2. **锁屏小组件 / 灵动岛**：常用指令一键直达。
3. **Foundation Models（iOS 26）**：用设备端大模型替换规则解析，支持自由表达和多步指令。
4. **记忆**：记下「家」「公司」两个常用地点，路线指令可以直接说「回家怎么走」。
