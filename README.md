# 禁漫阅读器 iOS 版（JMReader-iOS）

基于 **SwiftUI（iOS 16+，零第三方依赖）** 的 JMComic 原生 iPhone / iPad 客户端，完整移植桌面版协议与体验，并支持通过 GitHub Actions 云端自动编译未签名 `.ipa`。

## 主要功能

- **完整 JM 移动端协议**：AES-256-ECB 响应解密、多 API 域名自动故障切换、图片垂直分块反混淆还原（原生 CoreGraphics，支持 WebP/JPG/PNG/GIF）
- **发现与搜索**：周/月/日榜（今日为空自动回退本周）、关键词搜索、车号直达、最新/点心最多/收藏优先排序、标签/作者点选搜索
- **原生阅读器**：支持「连续滚动 / 单页 / 双页（右→左）」三种模式、双击缩放、点击隐显上下栏、滑块跳页、章末无缝衔接下一章、长章节内存窗口回收
- **书架与离线下载**：收藏、阅读历史、整本/选章离线下载（断网可读）、页内筛选
- **与 Windows 电脑版互通**：设置 → 备份与跨端同步支持导入/导出 `jmreader-backup-v1` JSON，和桌面版 `JMReader` 互导收藏与进度
- **多域名容错**：内置多组可用 API 与图片域名自动故障切换，也支持在设置里手动填自定义域名

---

## 第一步：通过 GitHub 云端生成 `.ipa`（无需 Mac）

1. 在 GitHub 上新建一个仓库（私有或公开均可，例如 `JMReader-iOS`）。
2. 在本目录（`E:\aiwork\JMReader-iOS`）执行推送：
   ```powershell
   cd E:\aiwork\JMReader-iOS
   git init -b main
   git add .
   git commit -m "init JMReader iOS v1.0.0"
   git remote add origin https://github.com/<你的用户名>/JMReader-iOS.git
   git push -u origin main
   ```
3. 打开仓库页面的 **Actions → Build iOS IPA**，等待约 2~3 分钟编译完成。
4. 点进该次构建页面，在底部 **Artifacts** 下载 `JMReader-iOS-unsigned-ipa`，解压即得 `JMReader-iOS-unsigned.ipa`。
   > 推送 `v1.0.0` 标签（`git tag v1.0.0 && git push origin v1.0.0`）还会自动生成 GitHub Release。

---

## 第二步：安装 `.ipa` 到 iPhone

- **巨魔（TrollStore）用户**：直接将 `JMReader-iOS-unsigned.ipa` 传到手机，用 TrollStore 打开永久安装，无需续签。
- **普通未越狱用户（Sideloadly / SideStore / AltStore）**：
  1. 在 Windows 安装 [Sideloadly](https://sideloadly.io/)（或使用手机端 SideStore）。
  2. 数据线连上 iPhone，把 `JMReader-iOS-unsigned.ipa` 拖进 Sideloadly，填 Apple ID 开始签名安装。
  3. 手机进入 **设置 → 通用 → VPN 与设备管理**，信任你的开发者证书即可打开使用（免费账号 7 天需续签一次；配合 SideStore 可在手机 Wi-Fi 下自动续签）。

## 本地 Mac 编译（如果你有 Mac）

```bash
brew install xcodegen
xcodegen generate
open JMReader.xcodeproj
```
