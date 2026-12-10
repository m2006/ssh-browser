# 澜览（代理浏览器）

独立的 iPhone 应用内浏览器：应用内代理（SSH / HTTP / SOCKS5 / 智能切换）与插件注入（用户脚本 / CSS / 内容拦截 / 扩展 content_scripts）。不是系统 VPN，也不是 Google 官方 Chrome。

- 显示名：澜览
- Bundle ID：`app.lan.sshbrowser`
- 版本：1.5.0（build 6）
- 部署目标：iOS 17+
- 打包：GitHub Actions + Xcode 26.3，产出未签名 IPA

## 功能

顶部地址栏 / 底部工具栏 / 多标签 / 无痕 / 起始页 / 谷歌网页登录 / 搜索引擎 / 书签 / 历史 / 下载 / 代理（直连、SSH、HTTP、SOCKS5、智能切换）/ 插件 / 智能体 / 外观 / 翻译 / 查找 / 桌面版 / 分享

## 打包

见 scripts/package-unsigned-ipa.sh
