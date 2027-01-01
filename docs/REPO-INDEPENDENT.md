# 仓库独立与产物保留

## 仓库已经是独立的
- `az09107822/Xiaomi-Pad-6S-Pro-16GB-1TB-macOS` 是 import 出来的独立仓库，GitHub 页面显示 **Fork: No**，不是 fork，不受上游 fork 限制（一个账号只能 fork 一次、删上游受影响等都不存在）。
- 上游更新靠手动同步，不会自动跟随；这是独立的代价。

## 产物为什么以前只能下载 1 天
- 不是仓库限制，是 workflow 里写死的：`.github/workflows/multiboot.yml` 的 esp-bundle 和 multiboot-uefi 两个 `upload-artifact` 步骤 `retention-days: 1`。
- 已改为 **30 天**（esp、uefi、tools 都是 30 天）。

## GitHub 上限与配额（大白话）
- 公开仓库产物最长保留 **90 天**（`retention-days` 1–90），不能永久；私有仓库最长 400 天。
- 免费账号产物存储配额 **500MB**（全账号共享）。esp+uefi 一次约 144MB，留 30 天期间构建多次会超配额，超了新产物上传会失败（或计费）。所以没设 90 天：30 天够下载，又不至于爆配额。构建频繁时删旧 run 的产物。
- root-storage 根镜像十几 GB，仍只留 1 天，不然一次就爆配额。

## 永久保存：Release
- 构建时勾 `publish_release=true`（默认关，防误发），会自动把 esp/uefi/tools 打包发到 GitHub Release，**永久保留**，单个文件上限 2GB，我们的包远小于此。
- 注意：esp 包里含这台平板的 macOS 数据种子（账号 miejianguo 免密码、序列号相关），公开 Release 谁都能下载。只在确定要长期保存时开，或发完下载后删 Release。
- 下载后先核对 `SHA256SUMS.txt` 再刷机，铁律不变。
