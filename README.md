# 小助 · iPhone 私人助理（第一阶段）

一个只给自己用、直接装在自己 iPhone 上的语音助手 App。这一版只做三件事：**查天气、算路线、记日程**，但三件事都做到了能真正用起来的程度——语音说一句就出结果卡片，日程会直接写进系统日历。

---

## 一、它能听懂什么

| 工具 | 示例说法 |
| --- | --- |
| 天气 | 明天广州天气 / 后天深圳气温多少 / 这里会下雨吗 / 要不要带伞 |
| 路线 | 从太古汇到正佳广场怎么走 / 走过去到天河城要多久 / 坐地铁从太古汇到珠江新城 / 骑车去体育中心 / 去白云机场怎么走 |
| 日程（写入） | 明天下午三点提醒我开会 / 周五上午十点半在珠江新城开会 / 今晚八点提醒我打电话给妈妈 |
| 日程（查询） | 今天有什么安排 / 帮我看看这周日程 |

说「我」或「这里」表示当前位置。时间支持：今天 / 明天 / 后天 / 大后天 / 周X / 下周X / 上午下午晚上 / 三点半 / 15:30 等中文说法。

---

## 二、依赖了哪些服务

只有路线需要一个 Key，其余全部走系统自带或公开接口：

- **天气**：Open-Meteo 公开接口（城市名 → 经纬度 → 当日与未来两天预报），免费、无需注册。
- **路线**：高德地图 Web 服务 API（POI 搜索 + 驾车/步行/骑行/公交四种算路），需要一个「Web服务」类型的 Key，个人免费额度对自用完全够。
- **日程**：EventKit，直接读写系统日历，写入时自动加提前 10 分钟提醒。
- **语音**：Speech 框架 + 麦克风，设备端识别优先（`requiresOnDeviceRecognition`），不支持时才走苹果服务器。

### 为什么路线从 MapKit 换成高德

苹果地图在中国大陆的底图数据本身就来自高德，但 MapKit 对第三方只开放了一部分能力：**公交/地铁算路在中国区直接不提供**，POI 搜索也明显偏弱，常见现象是地点被匹配到相邻的城市或者偏到几百米外。改成直接调高德接口后，公交换乘能给出具体线路、上车站和站数，跳转也变成高德自己的导航页。

注意坐标系：`CLLocation` 给的是 WGS-84，高德要 GCJ-02，代码里做了转换（`CoordinateConverter`），不转换会整体偏移几百米——这是接高德最容易踩的坑。

---

## 三、装到 iPhone 上（关键步骤）

### 第 0 步：Xcode 版本

开发机上一版是 Xcode 15.4（iOS 17.5 SDK），设备支持只到 iOS 16.4，装不进 iOS 17 以上的手机，而且缺少模拟器运行时会导致图标资源编译报 `Failed to locate any simulator runtime`。现在已升级到 **Xcode 27.2 / iOS 27.2 SDK**，两台 SDK 都实测编译通过，直接用即可。

### 第 1 步：打开工程

用 Xcode 的 File > Open 选 `XiaoZhu.xcodeproj`，或者命令行：

```bash
open "XiaoZhu.xcodeproj"
```

### 第 2 步：填高德 Key

1. 去 [lbs.amap.com](https://lbs.amap.com) 注册并实名认证，控制台 → 应用管理 → 我的应用 → 创建新应用 → 添加 Key，**服务平台选「Web服务」**（不是 iOS、不是 Web端JS）。
2. 把 `XiaoZhu/Secrets.example.xcconfig` 复制一份改名为 `Secrets.xcconfig`（同目录），把 Key 填进 `AMAP_KEY =` 后面。
3. 重新编译一次即可生效。

`Secrets.xcconfig` 已经写进 `.gitignore`，不会被提交到仓库——仓库是公开的，Key 泄露会被别人刷配额。不配置也能编译运行，只有路线功能会提示「还没配置高德 Key」。

### 第 3 步：配置签名

1. 左侧点蓝色工程图标 → TARGETS 下的 **XiaoZhu** → **Signing & Capabilities**
2. **Team** 选你的 Apple ID（没有就点 Add Account 登录，免费的就行，不用买 99 美元开发者账号）
3. **Bundle Identifier** 改成全球唯一的值，例如 `com.jerilyn.xiaozhu2026`。默认的 `com.jerilyn.xiaozhu` 如果提示被占用，加个数字就行。

### 第 4 步：手机准备

1. iPhone 用数据线连 Mac，手机上点「信任此电脑」
2. iPhone 上打开：**设置 > 隐私与安全性 > 开发者模式**，打开后重启手机（这一步不做，Xcode 会报 "Developer Mode disabled"）

### 第 5 步：运行

1. Xcode 顶部设备栏选中你的 iPhone
2. 点左上角 ▶️（或 ⌘R）
3. 第一次会在手机上弹权限，**麦克风、语音识别、日历、定位全部选允许**——少一个对应功能就用不了

### 第 6 步：如果 App 打不开，提示"不受信任的开发者"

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
    ├── RouteTool.swift         路线（高德 Web API）+ 坐标系转换
    ├── CalendarTool.swift      日程（EventKit）
    ├── LocationProvider.swift  一次性定位
    ├── Info.plist              权限说明文案 + Key 占位
    ├── Secrets.example.xcconfig Key 模板（真正的 Secrets.xcconfig 不入库）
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

1. **公交方案依赖高德的城市编码**。用「当前位置」出发时，代码会先反查一次 adcode；如果定位权限被拒，公交模式会直接提示换成具体地名，不会瞎给一条路线。
2. **意图解析是规则匹配，不是大模型**。说法太绕会退回帮助提示。好处是零成本、离线、响应快；后续可以接 Apple 的 Foundation Models 框架做自由表达理解（那一版才能真正"听懂人话"）。
3. **语音识别依赖网络**。中文设备端模型不一定可用，不可用时会走苹果服务器，断网就用不了语音，但打字一直可用。
4. **天气数据源是欧洲模型**，和国内 App 的体感数值会有细微差异，趋势判断没问题。天气和路线都需要联网，离线只剩日程可用。
5. **路线有免费配额**。高德个人 Key 有每日调用上限，超了会返回配额错误，第二天恢复；自用基本碰不到。

---

## 六、构建验证说明

- 全部 Swift 源码已通过 `swiftc -typecheck`（iOS 17.0 target，零警告）。
- 已在 **Xcode 27.2 / iOS 27.2 SDK** 上完整编译通过（模拟器与真机两个 SDK 均 `BUILD SUCCEEDED`，图标资源正常编译进 `Assets.car`）。
- 唯一残留警告是 `appintentsmetadataprocessor: no AppIntents.framework dependency found`，属于没有集成 App Intents 时的常规提示，可以忽略。

装机前要自己准备的两件事：在 Xcode 的 Settings > Accounts 登录一次 Apple ID（免费账号也行），然后在 target 的 Signing & Capabilities 里选中自己的 Team、把 Bundle ID 改成唯一值（例如 `com.jerilyn.xiaozhu2026`）。免费账号签出来的 App 有效期只有 7 天，到期需要重新编译一次；付费开发者账号（每年 99 美元）则是 1 年。

## 七、下一阶段可以加什么

1. **App Intents + Siri**：把三个能力注册成 App Intents，就能说「嘿 Siri，问小助明天天气」，不用打开 App。
2. **锁屏小组件 / 灵动岛**：常用指令一键直达。
3. **Foundation Models（iOS 26）**：用设备端大模型替换规则解析，支持自由表达和多步指令。
4. **记忆**：记下「家」「公司」两个常用地点，路线指令可以直接说「回家怎么走」。
