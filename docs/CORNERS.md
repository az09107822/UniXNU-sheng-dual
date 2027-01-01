# 全角落自检（corners）

对象：仓库 main `fb163cd`（907 文件，逐目录逐文件纯文本审查，不运行仓库代码）
+ merged4 暂存覆盖 + 本目录修复。自检 ≥200 项，致命 0（见 SELFCHECK-CORNERS.txt）。

## 已修复并暂存（本目录可直接提交）

- `docs/build-and-flash.md`（基于 merged4 版再修）：
  1. 删除 Option B「flash UniXNU to boot_b / set_active b」整段——本机已验证 slot a，
     只刷 boot_a；改为指向 esp persistent multiboot 一节。
  2. 「replace boot_a with boot_b if needed」改为 slot 不是 a 就停下报告。
  3. 「If current-slot is b, flash boot_b instead」改为 STOP 不刷、等确认。
  4. 首次开机自动登录账号 `unixnu` 改为 `miejianguo`（与下一行免密码说明一致）。
  5. 「Format esp with mkfs.fat」标题与紧随的 DO-NOT-FORMAT-ESP 自相矛盾，
     改为 Do NOT format esp、只挂载查看。

## 仓库内其余真问题（非致命，精确替换，提交时在 GitHub 上改这几行即可）

1. 扬声器数量写错（本机 6 扬声器：4 中低音 + 2 高音，不是 8）：
   - `docs/oppo-hw.md` 第 18、28、31 行 `8扬声器` → `6扬声器`（第 18 行
     `8扬声器CS35L43` → `6扬声器CS35L43`）。
   - `docs/OPPO-ADAPT.md` 第 14 行 `8扬声器+4麦` → `6扬声器+4麦`。
2. 旧仓库名残留注释：`scripts/patch-uefi-multiboot.py` 第 377 行
   `UniXNU-sheng-dual` → `Xiaomi-Pad-6S-Pro-16GB-1TB-macOS`（仅注释，不影响构建）。
3. `scripts/build-flash-image.sh` 第 45 行提示刷 spare slot boot_b——这是通用
   Linux 双启动脚本、不是本机安装路径；建议在该行前加警告：
   本机（slot a 已验证）不要照此刷 boot_b，安装只按 docs/一键安装.md。
4. `docs/ROUND-CHECK.md` 第 18 行键盘 872 是历史轮次记录（现行 785），
   建议标注「历史记录，现行 785」防误读；开发者日志 1020→872 同理为历史。

## 初查 FAIL 逐条结论（误报已修正检查口径）

- Swift fatalError：仅 `required init?(coder:)` 标准占位 + 指纹 IPC 测试宿主
  断言，非生产崩溃路径。
- 格式化 esp / sda30 / chmod 777 / write-all / pull_request_target：
  均为「不许/永不/无 …」警告文案；唯一真矛盾是 build-and-flash 标题，已修（上）。
- rm -rf EFI：均为 /tmp 暂存目录清理（EFI.new-run 暂存、读回校验、保留 prev），
  无直删 esp 上 EFI。
- 144Hz：均为拒绝/说明/变异测试文案，board.toml 锁定 vsync=120。
- 872：历史记录与数字巧合（porting.toml 字节数），现行 README/工具为 785。
- menu_timeout 5 秒：误报（状态小助手 5 秒采样、菜单停 15 秒），现行默认 30。
- patches/kits 空文件：均为 .gitkeep 占位，正常。
- unixnu 账号残留：HEADTOE/porting 历史记录；build-and-flash 第 128 行真残留已修。

## 覆盖角落

全部 14 个顶层目录、17 种扩展名；275 个 Python AST 解析、45 JSON、5 TOML、
3 plist 解析；11 workflow 权限/超时；10 Swift 括号平衡；53 shell shebang；
64 Markdown 相对链接；全文本 UTF-8/NUL/CRLF；密钥模式扫描；危险命令扫描；
board.toml 关键值；multiboot 默认参数与保留 30 天；工具/oppo-adapt 清单；
merged4 的 remote serial/tailscale、平板助手大按钮、两种连接文档。

## 残余如实

- 纯文本审查，未运行仓库代码；Swift 需 CI 编译。
- 真机未验证：PD 电压、指纹录入、SSH 真连、USB 串口设备名/波特率、第二开机。
- 上面「精确替换」4 项在提交前仍是仓库旧文案（非致命，不影响构建/刷机安全线）。
