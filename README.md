# 澜浏览器（SSH 代理浏览器）

独立的 iPhone 应用内浏览器：网页可走你自己的 SSH 服务器做本地 SOCKS5 代理（不是系统 VPN）。

- 显示名：澜浏览器
- Bundle ID：`app.lan.sshbrowser`
- 部署目标：iOS 17+（液态玻璃在 iOS 26+ 用系统 glassEffect）
- 打包：GitHub Actions + Xcode 26.3，产出未签名 IPA

## 功能

地址栏 / 前进后退刷新 / 多标签 / 书签 / 历史 / 下载 / SSH 代理 / 直连或 SSH 线路 / 本机网页翻译 / 页内查找 / 分享链接 / 加载与失败提示

## 打包

```bash
bash scripts/package-unsigned-ipa.sh
```
