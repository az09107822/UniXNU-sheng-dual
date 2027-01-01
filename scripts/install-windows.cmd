@echo off
chcp 65001 >nul
setlocal EnableDelayedExpansion
title UniXNU sheng 双系统一键安装引导 (Windows)

rem ============================================================
rem  Xiaomi-Pad-6S-Pro-16GB-1TB-macOS Windows 一键安装引导
rem  SPDX-License-Identifier: BSD-2-Clause-Patent
rem  适用: 小米平板 6S Pro (sheng) 16GB, Bootloader 已解锁
rem  安全原则:
rem    - macOS 根镜像只允许刷入 unixnu 分区, 严禁刷入安卓数据分区
rem    - 先 fastboot boot 内存验证, 人工确认菜单后才允许 flash boot_a
rem    - 每个不可逆步骤前必须输入 YES 确认; 失败即停, 不自动重试
rem    - GPT 与 stock boot.img 备份必须保留, 回滚方法见菜单 8
rem  详细文档: docs\一键安装.md
rem ============================================================

set "REPO=az09107822/Xiaomi-Pad-6S-Pro-16GB-1TB-macOS"
set "ESP_ARTIFACT=esp-bundle-macos-16k-16gb"
set "UEFI_ARTIFACT=multiboot-uefi-macos-16k-16gb"
set "ROOT=%~dp0.."
set "BACKUP=%ROOT%\backup-multiboot"
set "ESP_DIR=%ROOT%\%ESP_ARTIFACT%"
set "UEFI_DIR=%ROOT%\%UEFI_ARTIFACT%"
set "STOCK_BOOT=%ROOT%\stock-boot.img"
set "ROOT_IMG=%ROOT%\userdata-root.img"
set "PACKED=%ROOT%\multiboot-boot_a.img"

echo ============================================================
echo  UniXNU sheng 双系统一键安装引导
echo  仓库: %REPO%
echo  请先阅读 docs\一键安装.md, 并确认平板数据已备份。
echo ============================================================
echo.

rem ---------- 检测本机工具 ----------
set "PY="
where py >nul 2>nul && set "PY=py -3"
if not defined PY where python >nul 2>nul && set "PY=python"
if not defined PY (
  echo [缺失] 未找到 Python。请安装 Python 3 后重试:
  echo        https://www.python.org/downloads/windows/
  goto :fatal
)
where adb >nul 2>nul
if errorlevel 1 (
  echo [缺失] 未找到 adb。请下载 Google 官方 platform-tools 并把目录加入 PATH:
  echo        https://developer.android.com/tools/releases/platform-tools
  echo        本脚本不会自动安装驱动; 驱动问题请用小米官方驱动或 Windows 更新解决。
  goto :fatal
)
where fastboot >nul 2>nul
if errorlevel 1 (
  echo [缺失] 未找到 fastboot。请下载 Google 官方 platform-tools 并把目录加入 PATH:
  echo        https://developer.android.com/tools/releases/platform-tools
  goto :fatal
)
echo [OK] Python: %PY%
echo [OK] adb / fastboot 已找到。
if not exist "%BACKUP%" mkdir "%BACKUP%"
echo [OK] 备份目录: %BACKUP%
echo.

:menu
echo ------------------------------------------------------------
echo  请选择步骤 (请按顺序执行, 不要跳步):
echo    1  检测设备状态 (安卓 / TWRP / Fastboot / 未连接)
echo    2  下载并校验构建产物 (artifact + sha256)
echo    3  分区: 从 unixnu 尾部切出 esp (add-esp.py)
echo    4  刷 macOS 根镜像到 unixnu (全新安装才需要)
echo    5  打包并校验 multiboot-boot_a.img
echo    6  内存验证: fastboot boot (不落盘)
echo    7  落盘: flash boot_a (确认菜单正常后才可执行)
echo    8  回滚说明 (stock boot / GPT 备份)
echo    9  esp 暂存拷贝: EFI.new 暂存+读回校验+保留 prev (TWRP)
echo    0  退出
echo ------------------------------------------------------------
set "CHOICE="
set /p "CHOICE=输入数字后回车: "
if "%CHOICE%"=="1" goto :step_detect
if "%CHOICE%"=="2" goto :step_download
if "%CHOICE%"=="3" goto :step_partition
if "%CHOICE%"=="4" goto :step_flash_root
if "%CHOICE%"=="5" goto :step_pack
if "%CHOICE%"=="6" goto :step_ramtest
if "%CHOICE%"=="7" goto :step_flash_boot
if "%CHOICE%"=="8" goto :step_rollback
if "%CHOICE%"=="9" goto :step_esp
if "%CHOICE%"=="0" goto :end
echo 输入无效, 请重新选择。
goto :menu

rem ============================================================
:detect
rem 设置 STATE=android / twrp / fastboot / none, SERIAL=序列号
set "STATE=none"
set "SERIAL="
set "DEVCOUNT=0"
for /f "skip=1 tokens=1,2" %%a in ('adb devices 2^>nul') do (
  if "%%b"=="device" (
    set "SERIAL=%%a"
    set "STATE=android"
    set /a DEVCOUNT+=1
  )
  if "%%b"=="recovery" (
    set "SERIAL=%%a"
    set "STATE=twrp"
    set /a DEVCOUNT+=1
  )
)
if "%STATE%"=="android" (
  for /f "delims=" %%v in ('adb -s %SERIAL% shell getprop ro.twrp.version 2^>nul') do (
    if not "%%v"=="" set "STATE=twrp"
  )
)
if "%STATE%"=="multiple" (
  echo [停止] 检测到多台设备。只保留平板一台连接后重试, 防止刷错设备。
)
if "%STATE%"=="none" (
  for /f "tokens=1,2" %%a in ('fastboot devices 2^>nul') do (
    if "%%b"=="fastboot" (
      set "SERIAL=%%a"
      set "STATE=fastboot"
      set /a DEVCOUNT+=1
    )
  )
)
if %DEVCOUNT% GTR 1 set "STATE=multiple"
goto :eof

:fb_assert
rem 程序断言 (不再靠人眼看): %1=getvar名 %2=期望值; 不符返回 errorlevel 1
fastboot -s %SERIAL% getvar %~1 > "%TEMP%\sheng-fb.txt" 2>&1
%PY% -c "import re,sys; t=open(sys.argv[1],errors='ignore').read(); m=re.search(re.escape(sys.argv[2])+r':\s*(\S+)',t); print(sys.argv[2]+'='+(m.group(1) if m else '<missing>')); sys.exit(0 if m and m.group(1)==sys.argv[3] else 1)" "%TEMP%\sheng-fb.txt" "%~1" "%~2"
exit /b %errorlevel%

:report_state
call :detect
if "%STATE%"=="android" (
  echo [状态] 设备在安卓系统 (序列号 %SERIAL%)。
  echo        下一步: 分区/刷机前请关机, 按住音量上+电源进 TWRP,
  echo        或按住音量下+电源进 Fastboot, 然后回到菜单 1 重新检测。
)
if "%STATE%"=="twrp" (
  echo [状态] 设备在 TWRP recovery (序列号 %SERIAL%)。
  echo        请在 TWRP 里输入锁屏密码解密并挂载 Data, 保持 MTP 关闭,
  echo        然后可执行菜单 3 分区步骤。
)
if "%STATE%"=="fastboot" (
  echo [状态] 设备在 Fastboot 模式 (序列号 %SERIAL%)。
  echo        可执行菜单 4 刷根镜像 / 6 内存验证 / 7 落盘。
)
if "%STATE%"=="none" (
  echo [状态] 未检测到设备。
  echo        请检查: USB 数据线 (建议 USB-A 转 USB-C)、驱动、平板是否开机,
  echo        安卓下是否已开启 USB 调试并授权本电脑。处理好后回菜单 1 重测。
)
goto :eof

:confirm
rem 用法: call :confirm "提示文字" ; 输入 YES 返回 errorlevel 0
set "ANSWER="
set /p "ANSWER=%~1 输入 YES 确认, 其他任意输入取消: "
if "%ANSWER%"=="YES" exit /b 0
echo 已取消, 未执行任何写操作。
exit /b 1

rem ============================================================
:step_detect
call :report_state
echo.
goto :menu

:step_download
echo 构建产物来自 GitHub Actions 的 multiboot 工作流 (参数见 docs\一键安装.md)。
echo 下载方式一 (推荐, 需登录 GitHub): 打开仓库 Actions 页面, 进入成功的
echo   multiboot (HyperOS + macOS + ESP) 运行记录, 下载两个 artifact:
echo   %ESP_ARTIFACT% 与 %UEFI_ARTIFACT% (保留期 30 天)。
echo 下载方式二 (公开仓库免登录直链, nightly.link 固定 run, 不要用 branch 链接混版本):
echo   先在 Actions 找到成功的 run 编号, 链接形如:
echo   https://nightly.link/%REPO%/actions/runs/运行编号/%ESP_ARTIFACT%.zip
echo   https://nightly.link/%REPO%/actions/runs/运行编号/%UEFI_ARTIFACT%.zip
echo 解压后把两个文件夹放到仓库根目录, 并把官方 stock boot.img 放为:
echo   %STOCK_BOOT%
echo.
set "ZIP="
set /p "ZIP=输入要校验的 zip 完整路径 (sha256 校验不可跳过): "
if "%ZIP%"=="" (
  echo [停止] sha256 校验不可跳过。请输入 zip 路径和预期 sha256。
  goto :menu
)
if not exist "%ZIP%" (
  echo [失败] 文件不存在: %ZIP%
  goto :menu
)
set "EXPECT="
set /p "EXPECT=输入该文件预期的 sha256 (64 位十六进制): "
if "%EXPECT%"=="" (
  echo [停止] 未提供预期 sha256, 不做无校验使用。请从可信来源取得校验值。
  goto :menu
)
%PY% -c "import re,sys; sys.exit(0 if re.fullmatch(r'[0-9a-fA-F]{64}',sys.argv[1].strip()) else 1)" "%EXPECT%"
if errorlevel 1 (
  echo [停止] 预期 sha256 不是 64 位十六进制, 拒绝校验。
  goto :menu
)
set "ACTUAL="
for /f "skip=1 delims=" %%h in ('certutil -hashfile "%ZIP%" SHA256') do (
  if not defined ACTUAL set "ACTUAL=%%h"
)
set "ACTUAL=%ACTUAL: =%"
%PY% -c "import re,sys; sys.exit(0 if re.fullmatch(r'[0-9a-fA-F]{64}',sys.argv[1].strip()) else 1)" "%ACTUAL%"
if errorlevel 1 (
  echo [停止] certutil 输出异常, 未取得有效 sha256, 禁止继续。
  goto :menu
)
echo 实际 sha256: %ACTUAL%
echo 预期 sha256: %EXPECT%
if /i not "%ACTUAL%"=="%EXPECT%" (
  echo [停止] sha256 不一致! 文件可能损坏或被篡改, 禁止继续使用, 请重新下载。
  goto :menu
)
echo [OK] sha256 校验通过。
goto :menu

:step_partition
call :report_state
if not "%STATE%"=="twrp" (
  echo [停止] 分区必须在 TWRP (root adb) 下进行。请先进入 TWRP 并解密挂载 Data。
  goto :menu
)
echo.
echo 本步骤用 add-esp.py 从 unixnu 尾部切出约 2 GiB 的 esp 分区:
echo   - unixnu 起点不变, 已刷根镜像与已初始化 Data 不受影响
echo   - 切后 unixnu 必须仍不小于 839 GiB, 否则脚本拒绝执行
echo   - 原始 GPT 备份保存在你指定的新目录里, 请勿删除
echo.
echo 若是全新安装 (还没有 unixnu 分区), 本脚本不做首次分区:
echo   首次分区工具 partition.py 在 UniXNU/UniXNU core 仓库的 scripts\dual_sys,
echo   需要 WSL (Linux) 编译 f2fs-shrink, 例如在 WSL 里执行:
echo     git clone https://github.com/UniXNU/UniXNU.git
echo     cd UniXNU
echo     sudo apt install gcc-aarch64-linux-gnu
echo     mkdir -p out/dual_sys
echo     aarch64-linux-gnu-gcc -static -O2 -Wall -Wextra -Werror scripts/dual_sys/f2fs-shrink.c -o out/dual_sys/f2fs-shrink
echo   然后按 docs\build-and-flash.md 的 Dual-Boot 一节 plan/apply/verify,
echo   --size-gib 取值使安卓 userdata 保留 128 GiB。
echo.
set "OUTDIR="
set /p "OUTDIR=输入 GPT 备份/计划输出的新目录 (不存在的路径): "
if "%OUTDIR%"=="" goto :menu
echo [1/3] 只读计划 (plan, 不写设备)...
%PY% "%ROOT%\scripts\dual_sys\add-esp.py" plan --adb adb --serial %SERIAL% --size-gib 2 --output "%OUTDIR%-plan"
if errorlevel 1 (
  echo [停止] plan 失败, 未写设备。请看上方报错, 不要重试破坏性命令。
  goto :menu
)
echo 请核对上方计划: unixnu 起点不变, esp 约 2 GiB, 切后 unixnu 不小于 839 GiB。
call :confirm "确认无误后执行 apply 改写 GPT?"
if errorlevel 1 goto :menu
echo [2/3] 执行 apply (脚本还会要求键入确切确认短语)...
%PY% "%ROOT%\scripts\dual_sys\add-esp.py" apply --adb adb --serial %SERIAL% --size-gib 2 --output "%OUTDIR%"
if errorlevel 1 (
  echo [停止] apply 失败。不要重启平板, 保留备份目录 %OUTDIR% 并按文档排查。
  goto :menu
)
echo [3/3] 请在 TWRP 里重启回 recovery (Reboot - Recovery), 解密挂载 Data 后,
echo       回到本菜单再次进入步骤 3 并按提示运行 verify, 或手动执行:
echo   %PY% "%ROOT%\scripts\dual_sys\add-esp.py" verify --adb adb --plan "%OUTDIR%\plan.json"
echo verify 通过后, 用菜单 9 把 EFI 暂存拷贝进 esp (已有 esp 不格式化)。
goto :menu

:step_flash_root
call :report_state
if not "%STATE%"=="fastboot" (
  echo [停止] 刷根镜像需要在 Fastboot 模式。已初始化 Data 的机器请跳过本步, 重刷会清掉 macOS 数据。
  goto :menu
)
if not exist "%ROOT_IMG%" (
  echo [停止] 未找到根镜像: %ROOT_IMG%
  echo        它由 root-storage artifact 里的 userdata-root.img.zst 解压得到。
  goto :menu
)
call :fb_assert product sheng
if errorlevel 1 (
  echo [停止] product 不是 sheng, 禁止刷根镜像。
  goto :menu
)
fastboot -s %SERIAL% getvar partition-size:unixnu > "%TEMP%\sheng-fb.txt" 2>&1
%PY% -c "import os,re,sys; t=open(sys.argv[1],errors='ignore').read(); m=re.search(r'partition-size:unixnu:\s*(?:0x)?([0-9a-fA-F]+)',t); need=os.path.getsize(sys.argv[2]); ok=bool(m) and int(m.group(1),16)>=need and need>0; print('unixnu partition bytes='+(str(int(m.group(1),16)) if m else '<missing>')+' root img bytes='+str(need)); sys.exit(0 if ok else 1)" "%TEMP%\sheng-fb.txt" "%ROOT_IMG%"
if errorlevel 1 (
  echo [停止] unixnu 分区大小断言失败 (缺失/小于根镜像), 禁止刷写。
  goto :menu
)
echo 警告: 即将把 macOS 根镜像刷入 unixnu 分区。这会覆盖 unixnu 现有内容。
echo       本脚本只允许刷 unixnu, 绝不会刷安卓数据分区。
call :confirm "确认刷入 unixnu?"
if errorlevel 1 goto :menu
fastboot -s %SERIAL% flash unixnu "%ROOT_IMG%"
if errorlevel 1 (
  echo [停止] 刷写失败, 已停在安全状态, 未自动重试。请检查线缆/镜像后人工决定。
  goto :menu
)
echo [OK] 根镜像已刷入 unixnu。
goto :menu

:step_pack
if not exist "%STOCK_BOOT%" (
  echo [停止] 未找到官方 stock boot.img: %STOCK_BOOT%
  echo        请从与当前系统同版本的官方线刷包 images 目录取得, 不要用改过的 boot。
  goto :menu
)
if not exist "%UEFI_DIR%\uefi-payload.bin" (
  echo [停止] 未找到 %UEFI_DIR%\uefi-payload.bin, 请先完成菜单 2 下载解压。
  goto :menu
)
if not exist "%UEFI_DIR%\selector.bin" (
  echo [停止] 未找到 %UEFI_DIR%\selector.bin, 请先完成菜单 2 下载解压。
  goto :menu
)
if not exist "%BACKUP%\stock-boot.img.orig" (
  copy /y "%STOCK_BOOT%" "%BACKUP%\stock-boot.img.orig" >nul
  echo [OK] 已备份原始 stock boot.img 到 %BACKUP%\stock-boot.img.orig
)
echo 打包 multiboot-boot_a.img ...
%PY% "%ROOT%\scripts\pack-multiboot.py" pack --stock-boot "%STOCK_BOOT%" --uefi "%UEFI_DIR%\uefi-payload.bin" --selector "%UEFI_DIR%\selector.bin" -o "%PACKED%"
if errorlevel 1 (
  echo [停止] 打包失败, 未写设备。
  goto :menu
)
echo 校验打包结果...
%PY% "%ROOT%\scripts\pack-multiboot.py" verify "%PACKED%"
if errorlevel 1 (
  echo [停止] 校验失败, 禁止刷入该镜像。
  goto :menu
)
echo [OK] 打包并校验通过: %PACKED%
goto :menu

:step_ramtest
call :report_state
if not "%STATE%"=="fastboot" (
  echo [停止] 内存验证需要在 Fastboot 模式。
  goto :menu
)
if not exist "%PACKED%" (
  echo [停止] 未找到 %PACKED%, 请先完成菜单 5。
  goto :menu
)
call :fb_assert product sheng
if errorlevel 1 (
  echo [停止] product 不是 sheng, 禁止内存验证。
  goto :menu
)
echo 即将 fastboot boot 做内存验证 (不写 boot_a, 重启即恢复原样)。
echo 平板上应出现 UEFI 菜单, 含 HyperOS (Android) / macOS / Fastboot 三项,
echo 音量键移动, 电源键确认。请分别试进 macOS 与 HyperOS。
call :confirm "确认开始内存验证?"
if errorlevel 1 goto :menu
fastboot -s %SERIAL% boot "%PACKED%"
if errorlevel 1 (
  echo [停止] fastboot boot 失败, 未落盘, 平板仍是原系统。
  goto :menu
)
echo 请在平板上只确认菜单出现 (爪子图/MieJianguo/Initialize/HyperOS/Fastboot), 只选 Fastboot 退出, 不要试进 macOS/Initialize/HyperOS,
echo 全部正常后再回菜单 7 落盘; 有任何异常都不要落盘。
goto :menu

:step_flash_boot
call :report_state
if not "%STATE%"=="fastboot" (
  echo [停止] 落盘需要在 Fastboot 模式。
  goto :menu
)
if not exist "%PACKED%" (
  echo [停止] 未找到 %PACKED%, 请先完成菜单 5。
  goto :menu
)
if not exist "%BACKUP%\stock-boot.img.orig" (
  echo [停止] 未找到 stock boot 备份 %BACKUP%\stock-boot.img.orig, 禁止落盘。
  goto :menu
)
echo 落盘前最后确认:
echo   1. 已完成菜单 6 内存验证, 菜单含 HyperOS / macOS / Fastboot 三项
echo   2. macOS 与 HyperOS 都能正常进入
echo   3. stock boot 备份在 %BACKUP%
call :fb_assert current-slot a
if errorlevel 1 (
  echo [停止] current-slot 不是 a, 禁止落盘, 不要改刷 boot_b。
  goto :menu
)
call :fb_assert product sheng
if errorlevel 1 (
  echo [停止] product 不是 sheng, 禁止落盘。
  goto :menu
)
%PY% -c "import os,sys; sys.exit(0 if os.path.getsize(sys.argv[1])>1048576 else 1)" "%PACKED%"
if errorlevel 1 (
  echo [停止] 打包镜像异常小, 禁止落盘。
  goto :menu
)
call :confirm "确认把 multiboot 镜像刷入 boot_a?"
if errorlevel 1 goto :menu
fastboot -s %SERIAL% flash boot_a "%PACKED%"
if errorlevel 1 (
  echo [停止] flash boot_a 失败, 未自动重试。可按菜单 8 用 stock 备份还原。
  goto :menu
)
echo [OK] 已落盘。重启后应进入开机选择菜单。
call :confirm "现在重启平板?"
if errorlevel 1 goto :menu
fastboot -s %SERIAL% reboot
goto :menu

:step_esp
call :report_state
if not "%STATE%"=="twrp" (
  echo [停止] esp 拷贝必须在 TWRP (root adb) 下进行。
  goto :menu
)
if not exist "%ESP_DIR%\EFI\UniXNU\unixnu.toml" (
  echo [停止] 未找到 %ESP_DIR%\EFI\UniXNU\unixnu.toml, 请先完成菜单 2 下载解压并校验 sha256。
  goto :menu
)
echo 本步: esp 只用 /dev/block/by-name/esp, 核对约 2GiB 且与 unixnu 不同, 不格式化已有 esp。
echo 新 EFI/tools 先推 /tmp, 写 EFI.new-run/sheng-tools.new-run 暂存, sync 后读回 sha256 比对,
echo 再交换并保留 EFI.prev-run 回滚。禁止 rm -rf 现有 EFI 后直拷。
adb -s %SERIAL% shell "ls -l /dev/block/by-name/esp /dev/block/by-name/unixnu; blockdev --getsize64 /dev/block/by-name/esp"
adb -s %SERIAL% shell "SZ=$(blockdev --getsize64 /dev/block/by-name/esp); test $SZ -ge 1610612736 -a $SZ -le 2684354560 && test \"$(readlink -f /dev/block/by-name/esp)\" != \"$(readlink -f /dev/block/by-name/unixnu)\" && test \"$(readlink -f /dev/block/by-name/esp)\" != \"$(readlink -f /dev/block/by-name/userdata)\""
if errorlevel 1 (
  echo [停止] esp 大小/设备程序断言失败 (不是约2GiB, 或与 unixnu/userdata 同设备), 禁止拷贝。
  goto :menu
)
echo [OK] esp 大小与设备断言通过。
call :confirm "确认执行暂存拷贝?"
if errorlevel 1 goto :menu
adb -s %SERIAL% shell "rm -rf /tmp/EFI.new-run /tmp/sheng-tools.new-run"
adb -s %SERIAL% push "%ESP_DIR%\EFI" /tmp/EFI.new-run
if errorlevel 1 goto :esp_fail
adb -s %SERIAL% push "%ESP_DIR%\sheng-tools" /tmp/sheng-tools.new-run
if errorlevel 1 goto :esp_fail
adb -s %SERIAL% shell "mkdir -p /mnt/esp && (mountpoint -q /mnt/esp || mount -t vfat /dev/block/by-name/esp /mnt/esp) && test \"$(readlink -f $(awk '$2==\"/mnt/esp\"{print $1}' /proc/mounts))\" = \"$(readlink -f /dev/block/by-name/esp)\" && test ! -e /mnt/esp/EFI.prev-run && test ! -e /mnt/esp/sheng-tools.prev-run && rm -rf /mnt/esp/EFI.new-run /mnt/esp/sheng-tools.new-run && cp -r /tmp/EFI.new-run /mnt/esp/EFI.new-run && cp -r /tmp/sheng-tools.new-run /mnt/esp/sheng-tools.new-run && sync && grep -Eq '^timeout = (2[0-9]|[3-9][0-9])' /mnt/esp/EFI.new-run/UniXNU/unixnu.toml && grep -q MieJianguo /mnt/esp/EFI.new-run/UniXNU/unixnu.toml && grep -q 'action = \"android\"' /mnt/esp/EFI.new-run/UniXNU/unixnu.toml && grep -q 'action = \"fastboot\"' /mnt/esp/EFI.new-run/UniXNU/unixnu.toml"
if errorlevel 1 goto :esp_fail
echo 读回校验: 程序比对暂存 unixnu.toml + kernel.macho 的 sha256...
call :esp_sha_check "/mnt/esp/EFI.new-run/UniXNU/unixnu.toml" "%ESP_DIR%\EFI\UniXNU\unixnu.toml"
if errorlevel 1 goto :esp_fail
call :esp_sha_check "/mnt/esp/EFI.new-run/UniXNU/Payloads/kernel.macho" "%ESP_DIR%\EFI\UniXNU\Payloads\kernel.macho"
if errorlevel 1 goto :esp_fail
echo [OK] 读回 sha256 程序比对一致。
call :confirm "执行交换 (旧 EFI 保留为 EFI.prev-run)?"
if errorlevel 1 goto :menu
adb -s %SERIAL% shell "mv /mnt/esp/EFI /mnt/esp/EFI.prev-run 2>/dev/null; mv /mnt/esp/sheng-tools /mnt/esp/sheng-tools.prev-run 2>/dev/null; if ! mv /mnt/esp/EFI.new-run /mnt/esp/EFI; then mv /mnt/esp/EFI.prev-run /mnt/esp/EFI 2>/dev/null; mv /mnt/esp/sheng-tools.prev-run /mnt/esp/sheng-tools 2>/dev/null; sync; exit 1; fi; if ! mv /mnt/esp/sheng-tools.new-run /mnt/esp/sheng-tools; then mv /mnt/esp/sheng-tools.prev-run /mnt/esp/sheng-tools 2>/dev/null; sync; exit 1; fi; sync; grep -Eq '^timeout = (2[0-9]|[3-9][0-9])' /mnt/esp/EFI/UniXNU/unixnu.toml && grep -q MieJianguo /mnt/esp/EFI/UniXNU/unixnu.toml"
if errorlevel 1 goto :esp_fail
adb -s %SERIAL% shell "sync; umount /mnt/esp"
if errorlevel 1 goto :esp_fail
echo [OK] esp 暂存拷贝完成, 旧版保留在 EFI.prev-run, 桌面+工具确认后再清。
goto :menu
:esp_fail
echo [停止] esp 拷贝失败, 已停在安全状态, 未自动重试。旧 EFI 未动或保留在 EFI.prev-run。
goto :menu

rem 程序比对 sha256: %1=平板路径 %2=本地路径
:esp_sha_check
set "REMOTE_SHA="
for /f "tokens=1" %%h in ('adb -s %SERIAL% shell sha256sum %~1') do set "REMOTE_SHA=%%h"
set "LOCAL_SHA="
for /f "skip=1 delims=" %%h in ('certutil -hashfile "%~2" SHA256') do if not defined LOCAL_SHA set "LOCAL_SHA=%%h"
set "LOCAL_SHA=%LOCAL_SHA: =%"
echo   %~1 远端=%REMOTE_SHA% 本地=%LOCAL_SHA%
%PY% -c "import re,sys; a,b=sys.argv[1].strip().lower(),sys.argv[2].strip().lower(); sys.exit(0 if re.fullmatch(r'[0-9a-f]{64}',a) and a==b else 1)" "%REMOTE_SHA%" "%LOCAL_SHA%"
exit /b %errorlevel%


:step_rollback
echo 回滚方法 (详见 docs\一键安装.md):
echo.
echo 1. 还原 stock boot (去掉开机菜单, 回到原安卓启动):
echo      fastboot flash boot_a "%BACKUP%\stock-boot.img.orig"
echo    或从打包镜像解出原 stock:
echo      %PY% "%ROOT%\scripts\pack-multiboot.py" unpack "%PACKED%" -o recovered-stock-boot.img
echo.
echo 2. 还原 GPT (去掉 esp, unixnu 恢复原大小): 在 TWRP root adb 下,
echo    用 add-esp 备份目录里的 gpt-primary.before / gpt-backup.before
echo    按文档命令 dd 写回, 写后读回比对。注意: esp 上数据会丢失,
echo    且必须确认 unixnu 起点未变、Data 未被新数据覆盖到尾部区域。
echo.
echo 3. 只删 esp 文件: 在 TWRP 挂载 esp 后删除 EFI 目录即可, 不动 GPT。
echo.
echo 任何回滚前都先备份当前状态, 失败停在安全状态, 不要反复重试写命令。
goto :menu

:fatal
echo.
echo 环境未就绪, 已停止。处理好上方问题后重新运行本脚本。
pause
exit /b 1

:end
echo 已退出。备份目录 %BACKUP% 请长期保留。
endlocal
exit /b 0
