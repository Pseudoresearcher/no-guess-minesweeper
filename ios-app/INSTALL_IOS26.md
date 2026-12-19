# 无猜扫雷（Logic Minesweeper）iPhone / iOS 26 离线安装指南

本项目已包含完整的原生 **SwiftUI + CoreGraphics iOS App** 工程（`LogicMinesweeper.xcodeproj`），完全离线运行、零第三方依赖，支持 **iOS 17 ～ iOS 26** 及任意 iPhone 分辨率（横屏 / 竖屏自动铺满）。

> 说明：当前 Mac 仅安装了 Apple Command Line Tools（含 Swift 6.4.2，未安装完整的 `Xcode.app` 及 `iPhoneOS.sdk`），因此本机暂时无法直接编译 `.ipa` 二进制包。下方提供两种无需上架 App Store 的安装方式，任选其一即可。

---

## 方式一：本机 Xcode 一键直装到 iPhone（最直接，免费 Apple ID 即可）

1. 从 Mac App Store 免费安装 **Xcode**。
2. 双击打开工程文件：`LogicMinesweeper.xcodeproj`。
3. 顶部菜单 **Xcode → Settings → Accounts**，点左下角 `+` 登录你的个人 Apple ID（无需付费开发者账号）。
4. 在左侧点击 `LogicMinesweeper` 工程 → `TARGETS` 选 `LogicMinesweeper` → **Signing & Capabilities**：
   - 勾选 **Automatically manage signing**
   - **Team** 选择你的 Personal Team
   - **Bundle Identifier** 可改为唯一标识（如 `com.yourname.logicminesweeper`）
5. 用数据线连接 iPhone，在顶部设备栏选中你的 iPhone，按 **`Cmd + R`** 自动编译并安装到手机。
6. 首次在 iPhone 上运行前开启信任（iOS 26 路径）：
   - 开启开发者模式（仅首次）：**设置 → 隐私与安全性 → 开发者模式 → 开启并重启**
   - 信任证书：**设置 → 通用 → VPN 与设备管理 → 开发者 App → 点你的 Apple ID → 信任**
7. 完成后即可**完全离线**打开桌面上的「无猜扫雷」畅玩！

*(注：使用免费个人 Apple ID 签名的 App 有效期为 7 天，到期后连线再点一次 `Cmd + R` 或配合 SideStore 自动续签即可；若使用付费开发者账号则有效期 1 年。)*

---

## 方式二：不想在 Mac 装 Xcode → 用 GitHub Actions 云端打包 `.ipa` + Sideloadly / AltStore 安装

如果你不想在本地下载十几个 GB 的 Xcode：

1. 将整个 `no-guess-minesweeper` 目录推到你自己的 GitHub 仓库（私有仓库即可）。
2. 在 GitHub 网页端打开 **Actions → Build Unsigned iOS IPA → Run workflow**，约 2 分钟后即可在 Artifacts 下载编译好的 **`LogicMinesweeper-unsigned.ipa`**。
3. 在 Mac 上用免费的 **Sideloadly** 或 **AltStore / SideStore**，登录你的 Apple ID 把 `.ipa` 签装到 iPhone，然后在 iPhone **设置 → 通用 → VPN 与设备管理** 信任即可离线使用。
