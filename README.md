# 无猜扫雷 · Logic Minesweeper (iOS 26 / Web)

- **首击必安全 + 动态布雷**：点击第一格后动态排雷，保证 3×3 安全开局。
- **100% 纯逻辑无猜保证**：内置三层确定性逻辑求解器（L1 单格 → L2 相邻差分 → L3 局部组合约束与剩余总雷数全局推演）+ 求解器引导重排修复算法，全程无需盲猜。
- **iPhone 专属触控与横竖屏自适应**：
  - 任意手机分辨率、竖屏 / 横屏自动铺满；
  - 短按直接翻开（已插旗防误触），长按 0.26 秒弹出进度环并插旗；
  - 双击已翻开数字连片展开已确定的安全区域。

## 云端获取与安装方式

1. **云端原生 `.ipa` 安装包**：推送到 GitHub 后，`Build Unsigned iOS IPA` 工作流会自动在云端 macOS Xcode 编译并在 **Releases** 生成 `LogicMinesweeper-unsigned.ipa`，下载后用 Sideloadly / AltStore / SideStore 签装到 iPhone 并信任即可离线运行。
2. **云端离线全屏桌面版（GitHub Pages PWA）**：在仓库 **Settings → Pages → Source** 选择 **GitHub Actions**，部署后用 iPhone Safari 打开链接 → 点「分享 → 添加到主屏幕」，即成桌面全屏 App，**支持完全断网永久离线且无 7 天过期限制**。
