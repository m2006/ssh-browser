# 澜浏览器（代理浏览器）

独立的 iPhone 应用内浏览器：在完整 Chrome 风格浏览器基础上增加应用内代理（SSH / HTTP / SOCKS5，不是系统 VPN，也不是 Google 官方 Chrome）。

- 显示名：澜浏览器
- Bundle ID：`app.lan.sshbrowser`
- 版本：1.3.0（build 4）
- 部署目标：iOS 17+（液态玻璃在 iOS 26+ 用系统 glassEffect）
- 打包：GitHub Actions + Xcode 26.3，产出未签名 IPA

## 功能

顶部地址栏 / 底部工具栏（后退、前进、新建标签、标签页、菜单）/ 多标签缩略图 / 无痕标签 / WeTab 风格可个性化起始页（引擎 Logo、快捷 Logo、谷歌头像）/ 谷歌网页登录与应用内打开 Gmail / 自定义搜索引擎 / 书签 / 按日历史 / 下载 / 最近关闭的标签 / 代理（直连、我的 SSH、HTTP、SOCKS5）/ 外观与网页深色 / 清除浏览数据 / 本机网页翻译 / 页内查找 / 桌面版网站 / 分享链接

## 打包

```bash
bash scripts/package-unsigned-ipa.sh
```
