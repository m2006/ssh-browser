# 澜浏览器（SSH 代理浏览器）

独立的 iPhone 应用内浏览器：在完整 Chrome 风格浏览器基础上增加应用内 SSH SOCKS5 代理（不是系统 VPN，也不是 Google 官方 Chrome）。

- 显示名：澜浏览器
- Bundle ID：`app.lan.sshbrowser`
- 版本：1.1.0
- 部署目标：iOS 17+（液态玻璃在 iOS 26+ 用系统 glassEffect）
- 打包：GitHub Actions + Xcode 26.3，产出未签名 IPA

## 功能

顶部地址栏 / 底部工具栏 / 多标签缩略图 / 无痕标签 / 起始页 / 谷歌网页登录 / 书签 / 按日历史 / 下载 / 最近关闭的标签 / SSH 代理 / 搜索引擎 / 外观 / 清除浏览数据 / 本机网页翻译 / 页内查找 / 桌面版网站 / 分享链接

## 打包

```bash
bash scripts/package-unsigned-ipa.sh
```
