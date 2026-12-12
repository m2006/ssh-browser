# 架构说明

澜览是一个 **SwiftUI + WebKit** 的单体 iOS App，没有后端。所有状态都在本机，代理和插件也都在 App 进程内完成。

## 1. 总体结构

```
SSHBrowserApp
 └─ BrowserModel (@MainActor, ObservableObject)
      ├─ routes: RouteCenter        代理线路与状态
      ├─ prefs: PreferencesStore    浏览偏好
      ├─ plugins: PluginStore       插件与拦截规则
      ├─ blocker: ContentBlocker    内置广告拦截 + HTTPS 优先
      ├─ agent: AgentStore          智能体
      ├─ downloads: DownloadStore   下载记录
      ├─ history / bookmarks        浏览数据
      ├─ startPage                  起始页
      ├─ googleAccount              谷歌网页登录
      └─ favicons                   网站图标

BrowserChrome (SwiftUI)
 ├─ 地址栏 / 工具栏 / 状态覆盖层
 ├─ SidebarView：账号、线路状态、智能体 / 书签 / 历史 / 下载 / 设置
 ├─ 每个标签一个 BrowserWebView (UIViewRepresentable → WKWebView)
 └─ Sheets：设置、标签、书签、历史、下载、智能体、插件
```

关键设计：

- `BrowserModel` 是门面（facade），界面只和它交互；
- 子 Store 通过 `@EnvironmentObject` 或直接引用拿到；
- 所有 `@Published` 状态都在主线程更新；
- 网络 / SSH / 转发在后台队列或 `Task` 里执行，回调再切回 `MainActor`。

## 2. 标签与 WebView

`BrowserModel` 持有一个 `[BrowserTab]`，每个 `BrowserTab` 有独立的：

- `url` / `title` / `phase` / `addressText`
- `isIncognito`
- `desktopMode`
- `snapshotJPEG`（标签切换时的占位图）

`BrowserChrome` 为每个标签创建一个 `BrowserWebView`，通过 `.opacity` + `.allowsHitTesting` 切换显示，避免频繁销毁重建 WebView。

线路变化不会重建 WebView：`RouteCenter` 对外始终暴露同一个本地 SOCKS 端口（`frontPort`），SSH 连上/断开只更新分流器的上游。这样 WKWebView 的 `proxyConfigurations` 不会随每次重连变化，避开 WebKit 连接池复用旧端口的问题。

普通标签页会写入 `lan.browser.session.tabs`：网址、标题、桌面版设置和当前标签下标。冷启动时恢复为「待加载」状态：当前标签等代理就绪后加载，其它标签在第一次选中时才加载；无痕标签页不落盘。

### 命令模型

界面不直接操作 `WKWebView`，而是发命令：

```swift
enum BrowserCommand {
    case load(URL), reload, stop, goBack, goForward
    case find(String, Bool), clearFind
    case translateToChinese, restoreOriginal
    case setDesktopMode(Bool)
    case takeSnapshot, probeGoogleIdentity, extractPageContext
}
```

`BrowserModel.issue(_:)` 写入 `pendingCommand` 并递增 `commandNonce`；`updateUIView` 发现 nonce 变化后交给 Coordinator 执行。这样命令和视图生命周期解耦。

### 事件回传

`Coordinator` 把 WebKit 回调转成 `WebViewEvent`：

```swift
enum WebViewEvent {
    case phase(BrowserPhase)
    case title(String), url(URL)
    case loading(Bool, Double)
    case nav(canBack: Bool, canForward: Bool)
    case history(title: String, url: String)
    case download(DownloadItem)
    case toast(String, Bool)
    case translated(Bool)
    case snapshot(Data)
    case openURL(URL, newTab: Bool)
    case googleIdentity(email: String?, avatarDataURL: String?)
    case pageContext(title: String, url: URL?, text: String)
}
```

事件通过 `DispatchQueue.main.async` 回到 `BrowserChrome.handle(_:tabID:)`，再更新 `BrowserModel`。

## 3. 代理

见 [PROXY.md](PROXY.md)。核心对象：

- `RouteCenter`：用户配置、连接状态、自动重连、健康检查；
- `SSHTunnel`：SSH 连接、本地 SOCKS5、TOFU、掉线回调；
- `SmartProxyRouter`：本地 SOCKS5 + 域名规则 + 转发；
- `NetworkTuning`：TCP_NODELAY / keepalive / 超时；
- `BrowserWebView.applyProxy`：把 `BrowserProxySpec` 写进 `WKWebsiteDataStore.proxyConfigurations`。

线程模型：

- `RouteCenter` / `SWIFTUI` 状态：`@MainActor`
- `SSHTunnel` / `SmartProxyRouter`：非隔离类，内部用 `NSLock` 保护可变状态
- 连接转发：Network.framework 回调队列 + Swift `Task`
- NIO 通道：SSH 库的事件循环

## 4. 设置与持久化

| 数据 | 存储 |
|---|---|
| 偏好、书签、历史、下载记录、代理主机 / 端口 / 用户名 | `UserDefaults` |
| 标签页会话（网址 / 标题 / 桌面版，无痕除外） | `UserDefaults` |
| SSH 密码、SSH 私钥、智能体 API Key | 钥匙串 |
| SSH 主机指纹 | 钥匙串（按主机名） |
| 插件文件 | `Documents/LanPlugins/<uuid>/` |
| 下载文件 | `Documents/Downloads/` |
| 网页数据 | `WKWebsiteDataStore.default()`；无痕用 `.nonPersistent()` |

`PreferencesStore` / `RouteCenter` 在 `didSet` 里立即持久化，避免退出时丢设置。

## 5. 内容拦截

`ContentBlocker` 生成两组 JSON 规则：

1. **广告 / 追踪域名**：用 `url-filter` 匹配资源主机名，`trigger` 为 `block`；
2. **HTTPS 优先**：对 `http://` 主文档做 `make-https`，用 `unless-top-url` 排除局域网。

规则通过 `WKContentRuleListStore` 编译，编译结果由 WebKit 缓存；界面上的开关变化会递增 `revision`，触发 `BrowserWebView` 重新安装规则并刷新当前页。

## 6. 插件

`PluginStore` 支持：

- `.user.js` / `.js`：解析 GM 元数据，注入 `WKUserScript`；
- `.css`：注入用户样式；
- 内容拦截 JSON / Adblock 列表：编译成 `WKContentRuleList`；
- `.zip` / `.crx`：解析 `manifest.json`，只提取 `content_scripts` 的 JS / CSS。

导入时的安全措施：

- 拒绝绝对路径和 `..`，解压目标必须落在插件目录内；
- 条目数 ≤ 5000，单文件 ≤ 32 MB，解压总计 ≤ 100 MB；
- 不使用 `try!`，坏插件只报错不闪退。

## 7. 下载

`WKDownloadDelegate` 负责：

- 选择 `Documents/Downloads` 下的目标路径；
- 文件名清洗（去掉路径分隔符 / 控制字符，限制长度）；
- 并发下载按 `WKDownload` 对象分别记录，避免互相覆盖；
- 完成后写入 `DownloadStore`，失败时删除半成品并提示。

## 8. 构建与发布

- 工程使用 `PBXFileSystemSynchronizedRootGroup`，新增 Swift 文件放进 `SSHBrowser/` 即自动参与编译，不需要改 `project.pbxproj`。
- `scripts/package-unsigned-ipa.sh`：选择 Xcode 26.x → `xcodebuild` → 组装 `Payload/` → 校验 Info.plist / 架构 → 打 zip。
- GitHub Actions 在 `macos-15` 上执行同一脚本，上传未签名 IPA。
- 因为用了 `glassEffect`，必须 Xcode 26+；`SWIFT_VERSION = 5.0`、`SWIFT_STRICT_CONCURRENCY = minimal`。

## 9. 代码约定

- 面向用户的中文文案直接写在 View / Store 里；
- 错误统一用 `LocalizedError`，界面只显示 `localizedDescription`；
- 新增状态优先放在对应的 Store，不往 `BrowserModel` 里堆；
- 网络失败要可解释：告诉用户「哪一步失败、下一步做什么」；
- 安全相关的默认值是「失败关闭」，不要静默降级。

## 10. 智能体（1.5.5）

### 组成

```
AgentStore            请求、流式解析、工具循环、消息
AgentProfileStore     人格（名字 / 定位 / 语气 / 语言）
AgentMemoryStore      长期记忆（全局 / 网站 / 服务器）
AgentAttachmentLoader 图片压缩、OCR、PDF / 文本抽取
AgentPageScripts      页面快照与点击 / 填写 / 滚动脚本
VoiceSessionController 本机语音识别与朗读
```

视图：

- `AgentQuickPanelView`：顶栏 ✨ 打开的 86% 快捷面板；
- `AgentHomeView`：侧边栏进入的全屏页；
- `AgentChatContentView`：面板和全屏页共用的对话内容；
- `AgentVoiceView`：全屏语音对话。

### 提示词

```
基础安全策略
→ 人格（名字 / 定位 / persona / 语言）
→ 记忆（最多 12 条，和当前网站 / 服务器相关）
→ 当前页面标题、网址、正文
→ 工具与对话历史
```

网页正文被视为不可信数据；页面里要求执行操作或泄露信息的文字不会获得授权。

### 工具

原生工具通过 `AgentAction` + `BrowserModel.performAgentAction` 执行：

- 打开网址 / 搜索 / 新标签；
- `page_snapshot`：给可交互元素打 `data-lan-id`，返回紧凑列表；
- `click_element` / `fill_element` / `scroll_page`：通过 `AgentPageCommand` 发给对应标签页的 `WKWebView.evaluateJavaScript`，密码框拒绝填写。

页面命令是单通道异步结构：`BrowserModel.runAgentPageScript` 创建 continuation，`BrowserWebView` 执行后调用 `finishAgentPageScript` 回传；4 秒未响应会超时。

### 附件

- 图片：长边压到 1568px，JPEG 0.8，必要时 `Vision` 本机 OCR；
- 文件：文本 / 代码直接读，PDF 用 PDFKit 逐页抽文本；
- 发送时图片走 OpenAI `image_url`（data URL），接口拒绝时自动降级为 OCR 文本；
- 单文件上限 25 MB，长文本截断，附件正文只保留 30k 字符进入后续历史。

### 语音

- `SFSpeechRecognizer` + `AVAudioEngine`，优先 `requiresOnDeviceRecognition`；
- `AVSpeechSynthesizer` 本机朗读，按句排队；
- 1.25 秒静音判定说完；朗读结束自动回到聆听；点击声波球打断；
- 只把识别出的文字交给 `AgentStore`，音频不上传。
