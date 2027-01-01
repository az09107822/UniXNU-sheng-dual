# 全关联性自检（main 2c5fae0）

353 项交叉引用检查（workflow 顺序/产物/缓存键、seed 锚点、tools 清单 vs
first-boot 打开 vs 登录项 vs 退出清单、doctor/平板助手引用脚本、board 参数、
账号链、指纹链、PD/刷新/音质/swap 默认值链）。
修复前 343/353（10 FAIL，7 致命）；修复后 **353/353，致命清零**。
逐项见 SELFCHECK-CORRELATION.txt，检查器 check_correlation.py（只读文本）。

## 致命问题与修复（暂存 correlation-upload/，未 commit）
1. seed 缓存键漏 `scripts/oppo-adapt/**` 与 `board.toml`：只改 oppo 脚本
   （swap/指纹/刷新等内嵌 zip 内容）或 board 参数会复用旧 seed，刷完还是旧的。
   → restore/save 两处 key 补入。
2. 缓存 save 在 `always()` 下只看 package 成功：指纹 TA 校验失败（run16）
   仍会把 data.dbr 存进缓存，下次复用坏种子。
   → verify 步骤加 `id: verify_fp`，save 增加 macos 时 verify 成功门。
3. first-setup 的 swap/fingerprint 段在工具包安装之前跑，引用
   `~/sheng-tools/oppo-adapt/*.sh`：清数据重装第一次开机脚本还不存在，
   swap enable 与 sudo 指纹被静默跳过（默认值写了但没真开）。
   → 工具安装后补跑重试段（幂等）。
4. quit_running_tools 漏「平板助手/音效引擎」：升级覆盖正在运行的二进制。
   → 两处退出/轮询清单补齐 8 个 app。
5. 同版本跳过检查漏平板助手/音效引擎、安装后 chmod 漏 oppo-adapt/*.sh。
   → 补齐。

## 合并注意
- 本暂存 multiboot.yml 基于 2c5fae0；指纹 TA 打包路径修复（run16
  keymint not found）由并行任务处理，提交时两边 workflow 改动需合并，
  不要互相覆盖（本改动只动缓存键两行 + verify id + cache save 条件）。
- Swift 编译、真机效果仍需 CI/真机实证，未宣称。
