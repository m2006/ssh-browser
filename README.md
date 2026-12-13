# 澜览（Lan Browser）

[![Unsigned IPA](https://github.com/m2006/ssh-browser/actions/workflows/unsigned-ipa.yml/badge.svg)](https://github.com/m2006/ssh-browser/actions/workflows/unsigned-ipa.yml)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

一个运行在 iPhone 上的独立浏览器：**应用内 SSH 代理与按域名分流** ＋ **可扩展的网页增强**（用户脚本 / CSS / 内容拦截 / 扩展内容脚本）。

> **English** — Lan Browser is a standalone iPhone browser with an in-app SSH proxy and per-domain routing (some domains direct, some through your SSH server), plus page enhancements (userscripts, CSS, content blockers, ad blocking). It is **not** a system VPN, does not ship any servers or subscriptions, and only proxies its own web traffic. iOS 17+, built with Xcode 26.

> **不是系统 VPN，不是 Google Chrome，也不是任意门。**
> 只代理「澜览」自己的网页流量；不接管其它 App，不修改系统网络设置。
> 仓库里没有任何服务器、节点或订阅，请只连接**你自己的**服务器。

- 显示名：澜览
- Bundle ID：`app.lan.sshbrowser`
- 版本：1.7.1（build 25）
- 最低系统：iOS 17.0
- 构建：Xcode 26.x，GitHub Actions 产出未签名 IPA

---

## 目录

- [它适合谁](#它适合谁)
- [功能一览](#功能一览)
- [代理是怎么工作的](#代理是怎么工作的)
- [隐私与安全](#隐私与安全)
- [安装](#安装)
- [从源码构建](#从源码构建)
- [项目结构](#项目结构)
- [常见问题](#常见问题)
- [参与贡献](#参与贡献)

---

## 它适合谁

- 有自己的 Linux / NAS / 树莓派，想在外面用 SSH 隧道看网页的人
- 需要给浏览器单独走代理，但不想（或不能）开系统 VPN 的人
- 想给手机浏览器加用户脚本、自定义 CSS、拦截规则的折腾党
- 想读一份结构清楚的 SwiftUI + WebKit 浏览器实现的人

如果只是想要一个普通浏览器，Safari 更省事；如果要全局代理，请用系统 VPN 或 Tailscale 这类工具。

## 功能一览

### 浏览

- 顶部地址栏 + 底部工具栏、多标签、前进后退、下拉刷新
- 左上角侧边栏：账号、当前线路状态，以及智能体 / 书签 / 历史 / 下载 / 设置入口
- 重启 App 后恢复普通标签页（无痕标签页不保存）
- 无痕标签（独立数据存储，关闭后不留记录）
- 起始页主题、背景、搜索引擎（内置 + 自定义）
- 书签、历史（可单条左滑删除）、下载管理、分享
- 查找页内文字、桌面版网站、网页翻译（iOS 26 本机翻译）
- 网页深色 / 强制深色
- 整页翻译（系统本机翻译）：可手动翻译，也可在设置里开启「自动翻译外文页面」

### 代理

| 模式 | 说明 |
|---|---|
| 直连 | 网页直接走手机网络 |
| 我的 SSH | 全部网页通过你自己的 SSH 服务器建立本地 SOCKS，再由服务器访问目标网站 |
| 智能分流 | 本地 SOCKS 按域名规则分流：命中的域名走 SSH，其余按默认动作直连或走 SSH |

智能分流：

- **内置预设**（默认开启）：约 145 个常见国内域名直连，其余域名走 SSH，不用自己维护规则；
- **手动规则优先于预设**，可以单独把某个域名改成「走 SSH」或「直连」；
- 网页打开后，底部 `…` 菜单里有「当前网站改为直连 / 走 SSH」的一键开关；
- 按域名后缀匹配，`google.com` 也会匹配 `www.google.com`；
- `*.youtube.com` 只匹配子域和自身；
- 规则从上到下，第一条命中生效；
- 「走 SSH」的域名在 SSH 未连接时直接失败，不会偷偷直连；「直连」的域名不受 SSH 影响。

特点：

- 代理未就绪时**不会偷偷直连**（fail-closed），地址栏、书签、页面内跳转都一样
- SSH 主机密钥采用 TOFU：首次记录 SHA-256 指纹，之后必须一致
- **本地端口固定**：SSH 重连只换上游，WKWebView 不会拿着旧端口转圈
- SSH 掉线会自动清理死连接，并按 1s → 30s 退避自动重连（可在设置里关闭）
- SSH 握手 25 秒、目标通道 20 秒硬超时；健康检查每 24 秒发一次轻量探测，发现假死就重连
- 连接本地转发使用 `TCP_NODELAY`、keepalive 和连接超时，减少首屏慢和假死

详见 [docs/PROXY.md](docs/PROXY.md)。

### 拦截与增强

- **一键广告与追踪拦截**：内置 64 个常见广告 / 联盟 / 统计域名，编译为 `WKContentRuleList`，完全本机运行
- HTTPS 优先：能升级的 `http` 页面自动换成 `https`（跳过 localhost / 私有网段 / `.local`）
- 拦截明文 HTTP 主文档（局域网放行）
- 设置页可开关、可查看规则数量、可导入自定义拦截规则
- 插件：

| 类型 | 支持格式 |
|---|---|
| 用户脚本 | `.user.js` / `.js`（GM 元数据里的 `@match` / `@exclude` / `@run-at`） |
| 用户样式 | `.css` |
| 内容拦截 | Safari 内容拦截 JSON、简易广告规则列表（Adblock 语法） |
| 扩展包 | `.zip` / `.crx`，只提取 `content_scripts` 的 JS / CSS |

> 插件只在本应用的网页内容进程里运行，不能读取其它 App 的数据。
> 不要安装来源不明的脚本。

### 智能体

- 可配置任意 OpenAI 兼容接口（`/v1/chat/completions`），API Key 只保存在本机钥匙串
- 聊天记录保存在本机，退出重进自动恢复；支持多会话
- 顶栏 ✨ 轻点聊天、长按语音；语音在页面边缘显示流光，不离开网页
- **快捷面板**：顶栏 ✨ 打开约 86% 高度的面板，保留页面上下文；侧边栏进入全屏聊天页
- **人格与记忆**：可编辑人格（定位、语气、语言），长期记忆分全局 / 网站 / 服务器三种作用域
- **流式输出**：边生成边显示，可随时停止；推理模型的**思考过程**折叠展示
- **Markdown 渲染**：标题、列表、引用、行内格式和代码块（可一键复制）
- **附件**：照片、文件、PDF、代码；图片自动压缩并本机 OCR，模型不支持图片时退回文字
- **语音对话**：本机识别 + 本机朗读，连续对话、点击打断；音频不上传
- **网页操作**：读取页面元素、点击、填写、滚动；密码框会被拒绝
- 可读取当前页面标题 / 网址 / 正文作为上下文
- 不内置任何公共 Key，也不会上传到作者服务器

## 代理是怎么工作的

```
WKWebView
      │  (proxyConfigurations)
      ▼
127.0.0.1:SOCKS   ← 澜览在 App 内启动的本地 SOCKS5
      │
      ├─ 直连 ──────────────► 目标网站
      └─ 走 SSH ────────────► 你的 SSH 服务器 ──► 目标网站
```

- WKWebView 只能整体配置代理，不能按请求分流；所以「智能分流」用一个本地 SOCKS 按域名判断，再决定直连还是转给 SSH。
- SSH 模式下，目标域名由 SSH 服务器解析和连接，本机不做 DNS 查询。
- 代理是 App 级的：退出澜览后，其它 App 完全不受影响。

## 隐私与安全

- **没有遥测、没有账号体系、没有作者服务器**。所有设置、历史、书签、下载都在本机。
- SSH / 代理密码、私钥、智能体 API Key 存在 **钥匙串**，不写 `UserDefaults`。
- SSH 主机指纹按主机名保存在钥匙串，首次连接记录（TOFU），之后不一致直接拒绝。
- 广告拦截规则在本机编译，不上传浏览数据。
- 无痕标签使用 `WKWebsiteDataStore.nonPersistent()`。
- 插件解压有 Zip Slip 防护和体积上限，避免恶意插件写出目录或撑爆磁盘。
- 明文 HTTP 可一键拦截；HTTPS 优先默认开启。

安全模型、威胁边界和漏洞报告方式见 [SECURITY.md](SECURITY.md)。

## 安装

### 方式一：下载未签名 IPA 自行签名

到 [Releases](https://github.com/m2006/ssh-browser/releases) 下载 `SSHBrowser-*.ipa`，然后用你信任的签名工具（AltStore、Sideloadly、Xcode、自己的开发者证书等）签名安装。

- Bundle ID：`app.lan.sshbrowser`
- 架构：arm64
- 未签名 IPA 不能在未越狱设备上直接安装

### 方式二：自己编译

要求：

- macOS + **Xcode 26.x**（项目使用了 iOS 26 的 `glassEffect`，低版本 Xcode 编不过）
- 不需要 Apple 开发者账号也能编出未签名 IPA

```bash
git clone https://github.com/m2006/ssh-browser.git
cd ssh-browser
bash scripts/package-unsigned-ipa.sh
```

产物：`build/SSHBrowser-unsigned.ipa`

## 从源码构建（CI）

仓库自带 [`.github/workflows/unsigned-ipa.yml`](.github/workflows/unsigned-ipa.yml)：

- push 到 `main` 或手动 `workflow_dispatch` 时，在 `macos-15` 上构建
- 自动选择 Xcode 26.x
- 产出未签名 IPA artifact，保留 14 天
- 主 job 因运行器容量被取消时，才用 `macos-15-intel` 兜底；编译错误不会重复跑

## 项目结构

```
SSHBrowser/
├── SSHBrowserApp.swift          App 入口，注入全局对象
├── Info.plist
├── Services/
│   ├── BrowserModel.swift       标签、命令、下载、代理状态的门面
│   ├── BrowserStore.swift       偏好、书签、历史、下载、搜索引擎
│   ├── SSHTunnel.swift          SSH 连接、本地 SOCKS、TOFU、自动重连
│   ├── SmartProxyRouter.swift   本地 SOCKS5 + 域名分流（直连 / SSH）
│   ├── NetworkTuning.swift      TCP_NODELAY / keepalive / 连接超时
│   ├── ContentBlocker.swift     广告与追踪拦截、HTTPS 优先
│   ├── PluginStore.swift        插件导入、解压、注入
│   ├── AgentStore.swift         OpenAI 兼容智能体
│   ├── GoogleAccountStore.swift 谷歌网页登录状态
│   ├── FaviconStore.swift       网站图标
│   ├── StartPageStore.swift     起始页主题
│   └── KeychainStore.swift      钥匙串封装
├── Views/
│   ├── BrowserChrome.swift      主界面、工具栏、状态覆盖层
│   ├── BrowserWebView.swift     WKWebView 封装、下载、翻译
│   ├── Sheets.swift             设置、标签、书签、历史、下载等
│   └── PluginSettingsView.swift 插件管理
├── Theme/
│   └── LanTheme.swift           主题与样式
└── Assets.xcassets

docs/
├── ARCHITECTURE.md              数据流与关键模块
└── PROXY.md                     代理模式、排障与实现细节
```

架构细节见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## 常见问题

### 页面加载慢 / 偶尔断线？

1. 升级到 1.5.1+：这一版给本地转发加了 `TCP_NODELAY`、keepalive 和连接超时，并修复了 SSH 掉线后端口不清理的问题。
2. 确认 SSH 服务器没有闲置踢人（`ClientAliveInterval`）。
3. 手机切网（Wi-Fi ↔ 5G）后，App 会自动重连；如果状态停在「连接已断开」，点页面上的「重新连接」。
4. 智能分流模式下，规则里「走 SSH」的域名依赖 SSH 连接；没连上时会明确报错，不会偷偷直连，直连域名不受影响。

### 下载失败？

- 1.5.1 修复了转发连接在服务端关闭时过早断开，导致大文件下载被截断的问题。
- 下载保存在 App 的 `Documents/Downloads`，可在「下载内容」里分享或删除。
- 如果站点需要登录 / 防盗链，先在对应标签页打开一次再下载。

### 标签页重开 App 后没了？

1.5.2 起会保存普通标签页（网址、标题、桌面版设置）：杀掉 App 再打开时会自动恢复。无痕标签页不会保存。

如果仍然没有恢复，检查是否开启了「启动时进入无痕模式」——那种情况下会按设置直接开无痕起始页。

### 历史记录能单条删除吗？

可以。在「历史记录」里向左滑动任意一条，点「删除」即可；右上角「清除」仍然是全部清空。

### 网页翻译为什么漏掉侧边栏 / 菜单？

1.5.2 起改了翻译实现：

- 按文本节点逐个翻译并回写，不再给父元素打标记（旧实现会让同一元素下的多个文本节点互相覆盖，侧边栏最容易漏）；
- 页面后加载的内容（侧边栏、展开菜单、无限滚动）会在打开后持续补翻约 90 秒；
- 「恢复原文」改为重新加载页面，不再用 `document.write` 还原整页 HTML（旧实现会丢页面状态）。

如果仍然漏，通常是跨域 iframe 里的内容——浏览器安全策略不允许本机脚本访问。

### 为什么不是系统 VPN？

iOS 不允许普通 App 修改全局网络。澜览只在 WKWebView 的 `proxyConfigurations` 里配置代理，所以只影响自己的网页。要做全局代理，需要 Network Extension + VPN 配置，那是另一个工程。

更多排障见 [docs/PROXY.md](docs/PROXY.md#5-排障)。

## 参与贡献

见 [CONTRIBUTING.md](CONTRIBUTING.md)。欢迎：

- 补充广告 / 追踪域名
- 报告代理兼容性问题（请附代理类型、目标站点、复现步骤）
- 改进文档与英文翻译
- 提交可复现的 bug 或 PR

提交安全问题时请不要开公开 issue，按 [SECURITY.md](SECURITY.md) 私下联系。

## 免责声明

- 本项目只提供客户端，不提供任何服务器、节点或订阅。
- 请只连接你拥有或获授权使用的服务器。
- 使用代理服务时请遵守当地法律法规和目标网站的服务条款。
- 软件按「现状」提供，不保证适用于所有网络环境。

## 许可证

以 [Apache License 2.0](LICENSE) 授权，版权归 © 2026 m2006。

你可以自由使用、修改和分发，包括商业用途；分发时需要保留版权声明和许可证副本，修改过的文件需注明。第三方依赖的授权见 [NOTICE](NOTICE)。

## 更新记录

见 [CHANGELOG.md](CHANGELOG.md)。
