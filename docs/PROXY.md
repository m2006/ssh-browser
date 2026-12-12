# 代理实现与排障

本文说明澜览的代理链路、连接生命周期，以及「加载慢 / 断线 / 下载失败」的常见原因。

## 1. 为什么是应用内代理

iOS 上普通 App 不能修改系统网络。澜览只做两件事：

1. 在 App 进程里启动一个只监听 `127.0.0.1` 的本地 SOCKS5（SSH 模式 / 智能模式）；
2. 把这个本地端口写进 `WKWebsiteDataStore.proxyConfigurations`。

从 1.5.3 起，这个端口是**固定**的：`SSH` 和 `智能分流` 共用同一个前置分流器（`SmartProxyRouter`），重连只替换它的上游，不再换端口。

因此：

- 只影响澜览的网页，不影响其它 App；
- 不需要 Network Extension，也不需要 VPN 配置；
- 退出 App 后代理随之消失。

`proxyConfigurations` 是 iOS 17 的 API，所以项目最低要求 iOS 17。

## 2. 三种线路

### 直连（direct）

`proxyConfigurations = []`，WKWebView 直接访问目标。

### 我的 SSH（ssh）

```
WKWebView
  └─ SOCKS5 127.0.0.1:<固定端口>            前置分流器（全部走 SSH）
       └─ SOCKS5 127.0.0.1:<随机端口>        SSHTunnel 本地监听器
            └─ Citadel / NIOSSH direct-tcpip
                 └─► 你的 SSH 服务器 ──► 目标网站
```

- 目标域名交给 SSH 服务器解析，本机不做 DNS；
- 本地 SOCKS5 只接受 `CONNECT`；
- SSH 主机密钥 TOFU：首次连接把 SHA-256 指纹写入钥匙串，之后不一致直接失败；
- 连接成功后只更新前置分流器的上游；`WKWebsiteDataStore` 里的端口从头到尾不变。

### 智能分流（smart）

WKWebView 仍然只看到一个本地 SOCKS5，由 `SmartProxyRouter` 决定每个连接：

```
本地 SOCKS5 ──► 按 host 匹配规则
                  ├─ 直连：App 直接连目标
                  └─ 走 SSH：转给 SSH 的本地 SOCKS 端口
```

规则匹配：

- `example.com` 匹配 `example.com` 及其子域；
- `*.example.com` 只匹配子域和自身；
- 不区分大小写；
- 没有规则命中时使用「默认动作」；
- 规则要求走 SSH 但 SSH 未连接时 **fail-closed**，这条连接失败，不会退回直连；
- 「直连」的域名不依赖 SSH，SSH 掉线时仍能打开。

### 1.5.4 的智能预设

- 打开「内置预设：国内直连、其余走 SSH」后，`SmartProxyRouter` 收到的规则是「手动规则 + 内置直连域名」，默认动作固定为「走 SSH」；
- 手动规则排在预设前面，所以给 `google.com` 设「直连」或给 `baidu.com` 设「走 SSH」都会覆盖预设；
- 内置列表只包含域名后缀，不做 GeoIP；不在列表里的国内小众站点会走 SSH，可以手动加一条直连规则；
- 底部 `…` 菜单的「当前网站改为直连 / 走 SSH」会写入第一条手动规则，并立即重载当前页。

### 1.5.3 的稳定性调整

- 前置分流器端口固定，SSH 重连不会打断已建立的 WebView 代理配置；
- `SSHClient.connect` 增加 25 秒硬超时（Citadel 的 `connectTimeout` 只覆盖 TCP 建连）；
- 每条 `direct-tcpip` 通道建立增加 20 秒硬超时，连续 3 次超时判定连接假死；
- 健康检查每 8 秒看通道状态，每 24 秒执行一次 `true` 做应用层探测（12 秒超时）；
- 本地 SOCKS 握手 10 秒无数据即关闭，避免 WebKit 的 preconnect 长期占用连接；
- 上游未就绪时回 SOCKS「general failure」，而不是沉默地挂着或直连。

### 1.5.2 的分流语义

- 智能分流只有两种去向：**直连** 或 **走 SSH**，不再支持 HTTP / SOCKS5 外部代理；
- 分流器本身（本地 SOCKS）启动后，浏览器就可用；
- SSH 没连上时，只有规则里「走 SSH」的域名失败，直连域名照常打开；
- 如果全部规则都是直连、默认也是直连，可以不连 SSH，分流器只做直连转发。

## 3. 连接生命周期（1.5.1 起，1.5.3 改为固定前置端口）

### 建连

1. `SSHClient.connect` 完成 TCP + SSH 握手 + 主机密钥校验；
2. 启动 SSH 本地监听器（3 秒超时）；
3. 前置分流器已经对外提供固定端口，这里只更新它的上游，`WKWebsiteDataStore` 不需要改动；
4. 开始健康检查（每 8 秒看通道状态，每 24 秒发一次应用层探测）。

### 掉线

触发来源：

- NIO 的 `closeFuture`（服务器踢人、TCP RST、切网、休眠恢复）；
- 健康检查发现 `isConnected == false`。

处理：

1. 取消 SSH 本地监听器和所有转发连接，让正在等待的请求立即失败而不是挂住；
2. 清空 SSH 上游，界面显示「连接已断开，正在重连…」；前置分流器端口保持不变；
3. 按 `1s → 2s → 4s → 8s → 15s → 30s` 退避重连，最多 6 次（可在设置 → 代理 → 我的 SSH 里关闭）；
4. 连上后，因线路未就绪而失败的页面会自动重试一次；已经显示内容的页面只去掉顶部提示，不强制刷新。

用户主动点「断开」不会触发自动重连；关闭「掉线后自动重连」后，掉线会停在未连接状态。

### 回前台

如果本次前台成功连过、回前台时端口已失效，会自动恢复一次；从未连接过则不会突然弹连接。

## 4. 性能相关

1.5.1 对代理链路做了这些调整：

| 调整 | 作用 |
|---|---|
| `TCP_NODELAY = true` | 关闭 Nagle，避免小请求被合并导致首屏慢 |
| `keepalive`（30s / 10s / 3 次） | 及时发现被 NAT / 运营商回收的空闲连接 |
| `connectionTimeout = 12s` | 目标或上游不可达时快速失败，而不是长时间转圈 |
| `preferNoProxies = true` | 不让系统代理 / PAC 悄悄接管 App 自己的转发连接 |
| SSH 通道写不动时暂停读取本地连接 | 大文件下载不再无限堆内存 |
| 服务端关闭时先发 FIN 再收尾 | 下载最后一段不再被截断 |
| 每个下载用独立记录 | 并发下载不会互相覆盖文件名 |

## 5. 排障

### 一直显示「代理还没有就绪」

- 检查「设置 → 网络 → 代理」里的主机、端口、用户名、密码 / 私钥；
- SSH 私钥目前只支持**未加密**的 OpenSSH Ed25519 / RSA；
- 看状态行里的具体报错；
- 点页面上的「重新连接」，或进入设置重新连接。

### 首屏慢，但能打开

- 先升级到 1.5.1+；
- SSH 服务器到目标网站的线路可能本身慢，可在服务器上用 `curl -w` 对比；
- 智能分流模式下确认目标域名没有误命中「走 SSH」规则；
- 某些站点会加载大量第三方资源，先用「拦截广告与追踪」减少请求数。

### 用一会儿就断

- 服务器可能配置了 `ClientAliveInterval` / `ClientAliveCountMax`，空闲会被踢；
- 手机切网后旧 TCP 会失效，1.5.1 会自动重连；
- 如果状态停在「自动重连失败」，点「重新连接」或检查网络。

### 下载到一半失败 / 文件损坏

- 1.5.1 修复了转发层过早关闭连接的问题；
- 如果仍然复现，请记录：代理模式、目标 URL、文件大小、失败时的提示；
- iOS 可能暂停后台任务，下载大文件时尽量让 App 保持在前台；
- 部分站点会校验 Referer / Cookie，先在页面里正常打开再点下载。

### HTTPS 优先导致某些站点打不开

在「设置 → 隐私与安全」里关闭「HTTPS 优先」。规则会跳过 localhost、私有网段和 `.local`，但无法保证所有站点都支持 HTTPS。

## 6. 已知限制

- `WKWebView` 不能按请求设置不同代理，所以智能分流必须经过本地 SOCKS；
- 不支持 UDP（SOCKS5 UDP ASSOCIATE），浏览器网页场景够用；
- SSH 私钥不支持带口令的格式；
- 智能规则目前是域名后缀匹配，不做 GeoIP / CIDR；
- 代理只覆盖 WKWebView 和 App 内自带的网络请求（图标、智能体）；系统其它 App 不受影响；
- 智能分流下，图标 / 智能体请求也会经过本地 SOCKS，因此同样受规则约束。

## 7. 相关代码

| 文件 | 职责 |
|---|---|
| `SSHBrowser/Services/SSHTunnel.swift` | SSH 连接、本地 SOCKS、TOFU、掉线回调、自动重连 |
| `SSHBrowser/Services/SmartProxyRouter.swift` | 本地 SOCKS5、规则匹配、直连 / 转发到 SSH |
| `SSHBrowser/Services/NetworkTuning.swift` | TCP 参数 |
| `SSHBrowser/Views/BrowserWebView.swift` | `proxyConfigurations`、HTTP 拦截、下载 |
| `SSHBrowser/Views/BrowserChrome.swift` | 代理未就绪覆盖层、回前台恢复 |
