# 参与贡献

感谢有兴趣改进澜览。这个项目优先保证「代理不出错、数据不出本机、失败能看懂」，所以提交前请先读一遍下面的约定。

## 开发环境

- macOS + **Xcode 26.x**（`glassEffect` 需要 iOS 26 SDK）
- iOS 17+ 真机或模拟器（代理功能建议真机测试）
- 不需要 Apple 开发者账号即可编未签名包

```bash
git clone https://github.com/m2006/ssh-browser.git
cd ssh-browser
bash scripts/package-unsigned-ipa.sh
```

Xcode 里直接打开 `SSHBrowser.xcodeproj` 也可以；新增 Swift 文件放进 `SSHBrowser/` 会被自动纳入编译（工程使用 `PBXFileSystemSynchronizedRootGroup`）。

## 分支与提交

- 从 `main` 开分支：`fix/...`、`feat/...`、`docs/...`
- 提交信息用中文或英文都可以，但要说明**为什么改**，不要只写「update」
- 一个 PR 尽量只做一件事；大改动请先开 issue 讨论
- 不要提交：
  - 任何 token、密码、私钥、证书、`.env`
  - 真实服务器地址 / 域名 / 内网 IP
  - 构建产物（`build/`、`DerivedData/`）

> 仓库是公开的，提交前请假设所有人都会看到。

## 代码风格

- Swift 5，缩进 4 空格
- 新增状态优先放在对应 Store，不要都塞进 `BrowserModel`
- 面向用户的文案用中文，错误要说明「哪一步失败、下一步做什么」
- 网络 / 代理失败默认 **fail-closed**，不要静默直连
- 避免 `try!`、强解包、无限等待；网络操作要有超时
- 新增设置必须是真实可用的，不做装饰性开关

## 测试建议

提交代理相关改动时，至少覆盖：

| 场景 | 预期 |
|---|---|
| 直连打开 HTTPS 页面 | 正常 |
| SSH 连接 → 打开页面 → 断开 | 断开后不自动直连，界面提示明确 |
| SSH 连接中断（关 Wi-Fi / 服务器踢人） | 自动清理端口并按退避重连 |
| 智能模式：默认直连 + 单个域名走代理 | 规则命中的域名走代理，其它直连 |
| 代理未就绪时打开页面 | 阻止加载，提示配置代理 |
| 下载一个 > 10 MB 的文件 | 文件完整，下载记录可见 |
| 并发下载两个文件 | 两个文件都在，文件名不互相覆盖 |
| 导入恶意 zip（含 `../`） | 拒绝，不写出插件目录 |

没有条件测真机时，请在 PR 里写明「未真机验证」以及你覆盖到的部分。

## 新增广告 / 追踪域名

欢迎补充，但请：

1. 说明域名属于广告 / 联盟 / 统计 / 埋点；
2. 尽量不要误伤正常站点资源（尤其是 CDN、支付、登录）；
3. 在 PR 描述里给出一个能复现的页面或请求。

规则在 `SSHBrowser/Services/ContentBlocker.swift`，使用 `url-filter` 匹配资源主机名。

## 文档

- 用户向说明放 `README.md`
- 代理实现与排障放 `docs/PROXY.md`
- 架构与数据流放 `docs/ARCHITECTURE.md`
- 安全模型放 `SECURITY.md`

## PR

提交 PR 时请使用仓库的 PR 模板，写清楚：

- 改了什么、为什么改
- 怎么验证的（命令 / 设备 / 系统版本）
- 有没有行为变化或兼容性影响
- 截图（界面改动）

CI 会跑未签名 IPA 构建；编译不通过不会合并。

## 许可证

提交 PR 即表示你同意以本仓库的 [Apache License 2.0](LICENSE) 授权你的贡献。

## 安全问题

不要开公开 issue，按 [SECURITY.md](SECURITY.md) 私下报告。
