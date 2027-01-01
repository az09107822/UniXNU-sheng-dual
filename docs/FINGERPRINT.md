# 指纹适配（小米平板 6S Pro / sheng）

## 硬件
- 电源键集成的侧边指纹，传感器 **FPC1020**（UniXNU-sheng 状态表与内核
  `kern.unixnu_fingerprint: sensor=fpc1020` 佐证）。
- OPPO Pad Mini 没有指纹硬件（用 PIN/九宫格锁屏替代），无可抄的指纹实现；
  本机指纹路线是上游 UniXNU 原生实现，比 OPPO 更强。

## 驱动现状（已在系统里，不用重写）
- `board.toml`：`fingerprint=1` 内核开关 + `"fingerprint" = true` 已开。
- 上游：NativeTouchID / `sheng-biometricd`，系统设置「Touch ID 与密码」原生录入，
  QSEE TA 自动提取（`fpcsheng.mbn` + `keymint.mbn`，来自自有固件包）。
- 已知坑（上游 issue #387）：CI 中 stage-fingerprint-firmware 在
  extract-sheng-firmware 之前跑时 `keymint.mbn` 静默缺失，录入报
  `enroll setup failed rc=5 ta=-1`。修复：构建提取顺序对调 +
  `UNIXNU_REQUIRE_FINGERPRINT_TA=1` 让缺失时构建直接失败明示；
  临时修复把自有固件的 keymint.mbn 放到
  `/private/var/ngpu/firmware/qcom/sm8550/sheng/`（root:wheel 0644）即恢复，不用重启。

## 本次适配（用户层）
- `scripts/oppo-adapt/fingerprint.sh`：status/enroll/enable-sudo/disable-sudo/
  unlock-on/unlock-off。只查固件存在不读内容，绝不读/导出/上传模板，不联网。
- 平板助手「指纹」：状态报告 + LAContext 授权测试（轻触电源键），
  未录入时直达系统设置录入页。
- doctor：指纹传感器/已录个数/keymint+fpcsheng/pam_tid 只读报告与人话结论。
- first-setup 系统级默认开（ENABLE_FINGERPRINT=1）：bioutil 解锁开关 +
  sudo pam_tid（sudo_local，更新不覆盖），清数据重装后仍在。
  录入必须本人手指完成，脚本不代录。

## 边界（明说）
- **无 Secure Enclave**：Apple Pay / Touch ID 支付不可用；FileVault 与
  iCloud 端到端加密受 `aks-keybag=0` 限制，与指纹无关。
- 账号 miejianguo 免密码 + 唤醒免密码是用户决定：指纹主要用于授权/sudo/
  系统设置确认；想锁屏指纹解锁，录完后在系统设置开启锁屏密码。
- 模板只存本机（/var/db/sheng-fp、/private/var/db/sheng-touchid，系统管理），
  生物数据不外传；诊断报告只含个数与状态，不含模板。
- 真机验证标准：doctor 指纹已录≥1、平板助手授权测试通过、sudo 摸指纹通过、
  重启后仍可用。Swift 需 CI 编译实证。

## CI 链审计（2027-01-01，multiboot workflow）

审计对象：本仓库 `.github/workflows/multiboot.yml` + `board.toml`
（只读分析，未提交、未下载/外传任何 TA 本体）。上游 #387 根因：
`stage-fingerprint-firmware.py` 在 `build-boot-runtime.py` 内先于
`extract-sheng-firmware.py` 跑，`UNIXNU_REQUIRE_FINGERPRINT_TA` 未设时
`keymint.mbn`/`fpcsheng.mbn` 静默跳过；fpc 有 `modem:fpcsheng` 回退，
keymint 无回退，录入报 `enroll setup failed rc=5 ta=-1`。

审计结论（修复前）：

- 开关已开：macOS `kernel_args` 含 `fingerprint=1`，
  `payload.runtime.fingerprint = true`；macOS `firmware_tools` 只有
  stage-video/stage-devauth，指纹 staging 由 `fingerprint=true` 在
  核心 runtime 内驱动。
- 同病：workflow 全文从未提 fingerprint/keymint/fpcsheng，未设
  `UNIXNU_REQUIRE_FINGERPRINT_TA`，只有一个 `scripts/package.sh` 步骤
  继承上游顺序，产物校验也不查两个 TA。干净 runner 上预期同样缺
  keymint（本审计未拿自家 run 日志实证，是「无任何防线」结论）。
- 额外坑：data seed 缓存 key 无指纹标记，修复后仍可能恢复到修复前
  缺 TA 的旧 `data.dbr` 继续出货。

本次修复（只改 `multiboot.yml`）：

1. 提取顺序：打包前（仅 `os=macos`）先跑 board.toml preflight 已声明的
   `download-sheng-firmware.py` + `extract-sheng-firmware.py
   --delete-archive`，并校验 `.cache/firmware/qcom/sm8550/sheng/` 下
   `keymint.mbn`+`fpcsheng.mbn` 非空；开关被关、上游脚本改名/消失也
   直接失败明示。提取完成有记录（porting-inputs.json），后续 preflight
   应跳过 7.6GiB 归档重下；最坏多下一次，只费时不影响正确性。
2. 失败明示：打包步骤 `UNIXNU_REQUIRE_FINGERPRINT_TA=1`（仅 macos；
   iPadOS profile 未开指纹，设 0 不误伤）。
3. 产物校验：打包后、ESP 组装/上传前，两个 TA 必须在打包 runtime
   目录下非空存在，否则整 job 失败不上传；日志只记路径与字节数。
4. 缓存失效：seed 缓存 key 加 `-fp1-`（restore+save 两处）。
   **修复后首跑请用 `init_data=true`** 生成新 seed；`init_data=false`
   且无其它已存 seed 时可能因无 seed 停下，好过静默复用坏 seed。

未覆盖：`package.yml`、`package-boot-modes.yml` 同样调 package.sh 且
未设 REQUIRE 变量，需同样三步后产物才可信；本次按任务只动 multiboot。
上游在核心内调序/`loadKmTa()` 回退仍是上游的事，本修复是设备仓库侧
绕开顺序。真机确认仍欠：首个修复构建装上后
`ls -l /private/var/ngpu/firmware/qcom/sm8550/sheng/` 应有两 TA，
再到系统设置录指纹；在此之前只是「写进暂存+自检」，不是「平板能用」。
