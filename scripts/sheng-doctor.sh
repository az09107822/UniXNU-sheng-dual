#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# sheng-doctor：一键只读诊断（在 macOS 里运行）
# 用法：sh sheng-doctor.sh
# 只读取系统状态，不修改任何设置。运行完会生成一个报告文件，
# 把报告发给帮你的人，就能判断平板为什么卡。
# 思路借鉴 OPPO-Pad-Mini-macOS-Release 的只读诊断采集
# （GuangYiDing，BSD-2-Clause-Patent）与 Snapdragon8Elite-Hackintosh
# 的 doctor.sh（mccding，MIT），采集项换成 sheng 的。
# 含充电诊断段：kern.unixnu_charger_diag / kern.unixnu_charge_limit
# （非 0 时警告并给出关闭命令）与 pmset 待机耗电设置检查，均为只读。
set -u

REPORT="$HOME/Desktop/sheng-诊断报告.txt"
# 临时目录只能用 mktemp 新建的、带固定前缀的目录；建不出来就不用临时目录，
# 绝不回退到 /tmp 这类现成目录（以前回退后结尾 rm -rf 会删掉整个 /tmp）。
TMP=$(mktemp -d "${TMPDIR:-/tmp}/sheng-doctor.XXXXXX" 2>/dev/null) || TMP=""
case "$TMP" in
  */sheng-doctor.*) ;;
  *) TMP="" ;;
esac
if [ -n "$TMP" ] && [ -d "$TMP" ]; then
  RAW="$TMP/sheng-doctor-raw.txt"
  : > "$RAW" 2>/dev/null || RAW=/dev/null
else
  TMP=""
  RAW=/dev/null
fi
# 删除临时目录前再校验：非空、是目录、路径带 sheng-doctor. 前缀，三样都满足才删。
cleanup_tmp() {
  case "${TMP:-}" in
    */sheng-doctor.*)
      if [ -n "$TMP" ] && [ -d "$TMP" ]; then
        rm -rf -- "$TMP" 2>/dev/null || true
      fi
      ;;
  esac
}
trap cleanup_tmp EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

say() { printf '%s\n' "$*"; }
raw() { printf '%s\n' "$*" >> "$RAW"; }

# 安全读取：命令失败或字段不存在时返回空，不报错、不中断。
# 每条命令限时 5 秒（mdutil/ps 挂住不能让诊断永久卡死、胶囊按钮失效）：
# 有 timeout/gtimeout 用它，没有就用 perl alarm 兜底。
get() {
  if command -v timeout >/dev/null 2>&1; then
    timeout 5 "$@" 2>/dev/null || true
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout 5 "$@" 2>/dev/null || true
  elif command -v perl >/dev/null 2>&1; then
    perl -e 'alarm 5; exec @ARGV' "$@" 2>/dev/null || true
  else
    "$@" 2>/dev/null || true
  fi
}

say "正在检查平板状态，请等几秒……"
say ""

# --- 采集 -----------------------------------------------------------------
UPTIME=$(get sysctl -n kern.boottime)
BOOT_EPOCH=$(printf '%s' "$UPTIME" | sed -n 's/.*sec = \([0-9]*\).*/\1/p')
NOW=$(date +%s)
UP_HOURS="未知"
case "${BOOT_EPOCH:-}" in ''|*[!0-9]*) BOOT_EPOCH="";; esac
# boottime sec 为 0/异常时 (NOW-0)/3600 会算出几十万小时，必须校验范围
if [ -n "$BOOT_EPOCH" ] && [ "$BOOT_EPOCH" -gt 1577836800 ] && [ "$BOOT_EPOCH" -le "$NOW" ]; then
  UP_HOURS=$(( (NOW - BOOT_EPOCH) / 3600 ))
fi

SWAP=$(get sysctl -n vm.swapusage)
SWAP_USED=$(printf '%s' "$SWAP" | sed -n 's/.*used = \([0-9.]*\)M.*/\1/p')
SWAP_USED=${SWAP_USED:-0}

MEM_PRESSURE=$(get sysctl -n kern.memorystatus_vm_pressure_level)
PAGE_SIZE=$(get sysctl -n vm.pagesize); PAGE_SIZE=${PAGE_SIZE:-16384}
VMSTAT=$(get vm_stat)
free_pages=$(printf '%s\n' "$VMSTAT" | sed -n 's/Pages free:[[:space:]]*\([0-9]*\).*/\1/p')
inactive_pages=$(printf '%s\n' "$VMSTAT" | sed -n 's/Pages inactive:[[:space:]]*\([0-9]*\).*/\1/p')
free_gib="?"
if [ -n "${free_pages:-}" ] && [ -n "${inactive_pages:-}" ]; then
  free_gib=$(( (free_pages + inactive_pages) * PAGE_SIZE / 1073741824 ))
fi

CPUFREQ=$(get sysctl -n kern.unixnu_cpufreq)
THERMAL=$(printf '%s' "$CPUFREQ" | sed -n 's/.*thermal_level=\([0-9]*\).*/\1/p')
DISP=$(get sysctl -n kern.unixnu_disp_diag)

SPOTLIGHT=$(get mdutil -s /System/Volumes/Data)
MDS_CPU=$(get ps -Ao %cpu,comm | awk '$2 ~ /mds|mdworker/ {s+=$1} END {printf "%.0f", s+0}')
MDS_CPU=${MDS_CPU:-0}

PMSET_BATT=$(get pmset -g batt)
# 注意：不能用 sed 's/.*\([0-9]*\)%;.*/\1/'，贪婪 .* 会把数字吃掉只剩空。
BATTERY=$(printf '%s\n' "$PMSET_BATT" | grep -o '[0-9][0-9]*%' | head -1 | tr -d '%')
TOPCPU=$(get ps -Ao %cpu,comm -r | head -6 | tail -5)
INSTALLD_CPU=$(get ps -Ao %cpu,comm | awk '$2 ~ /system_installd/ {s+=$1} END {printf "%.0f", s+0}')
INSTALLD_CPU=${INSTALLD_CPU:-0}
TEMP_LINE=$(printf '%s\n' "$DISP" | grep '\[thermal\]' | head -1)
LAG_LINE=$(printf '%s\n' "$DISP" | grep '\[mfb lag\]' | head -1)

# --- 充电诊断采集 -----------------------------------------------------------
# kern.unixnu_charger_diag 是内核只读充电遥测（多行 key=value 文本，见
# package/BootDiagExport.c）；旧版本系统没有这个字段，读不到就跳过、不报警。
# kern.unixnu_charge_limit 是可选充电上限：0=关，60..95=充到该百分比停充
# （读不用权限，改要 sudo）。
CHARGER_DIAG=$(get sysctl -n kern.unixnu_charger_diag)
CHARGE_LIMIT=$(get sysctl -n kern.unixnu_charge_limit)
CHARGER_TYPE=$(printf '%s\n' "$CHARGER_DIAG" | sed -n 's/^charger:.* type=\([0-9-]*\).*/\1/p' | head -1)
CHARGER_REAL=$(printf '%s\n' "$CHARGER_DIAG" | sed -n 's/^charger:.* real=\([0-9-]*\).*/\1/p' | head -1)
CHARGER_MV=$(printf '%s\n' "$CHARGER_DIAG" | sed -n 's/^charger:.* mv=\([0-9-]*\).*/\1/p' | head -1)
CHARGER_MA=$(printf '%s\n' "$CHARGER_DIAG" | sed -n 's/^charger:.* ma=\([0-9-]*\).*/\1/p' | head -1)
CHARGER_ON=$(printf '%s\n' "$CHARGER_DIAG" | sed -n 's/^charger: on=\([0-9-]*\).*/\1/p' | head -1)
CHARGER_PCT=$(printf '%s\n' "$CHARGER_DIAG" | sed -n 's/^battery:.* pct=\([0-9-]*\).*/\1/p' | head -1)
# pmset 读不到电量时，用内核充电诊断里的电量百分比兜底。
if [ -z "${BATTERY:-}" ]; then
  case "${CHARGER_PCT:-}" in ''|*[!0-9]*) ;; *) BATTERY=$CHARGER_PCT;; esac
fi
# pmset 当前电源设置（待机耗电相关项在下面判断）
PMSET=$(get pmset -g)
pmset_val() { printf '%s\n' "$PMSET" | awk -v k="$1" '$1 == k {print $2; exit}'; }
PM_POWERNAP=$(pmset_val powernap)
PM_TCPKEEPALIVE=$(pmset_val tcpkeepalive)
PM_DISPLAYSLEEP=$(pmset_val displaysleep)
# 刷新率：偏好（默认120锁定）+ 系统报的显示模式，只读
REFRESH_PREF=$(get defaults read org.unixnu.sheng.refresh rate)
case "${REFRESH_PREF:-}" in ''|*[!0-9]*) REFRESH_PREF=120;; esac
DISPLAY_MODES=$(get system_profiler SPDisplaysDataType | grep -iE "resolution|refresh|UI Looks like" | head -4)

raw "=== sheng-doctor 原始数据 $(date) ==="
raw "开机时长(小时): $UP_HOURS"
raw "swap: $SWAP"
raw "dynamic_pager: $(pgrep -x dynamic_pager >/dev/null 2>&1 && echo running || echo not-running)"
raw "vm_volume: $([ -d /System/Volumes/VM ] && echo present || echo absent)"
raw "swap_pref: enabled=$(defaults read org.unixnu.sheng.swap enabled 2>/dev/null || echo unset) cap_gib=$(defaults read org.unixnu.sheng.swap cap_gib 2>/dev/null || echo unset)"
raw "内存压力等级: ${MEM_PRESSURE:-未知}  可用内存约(GiB): $free_gib"
raw "cpufreq: ${CPUFREQ:-无此字段}"
raw "disp_diag: ${DISP:-无此字段}"
raw "Spotlight: ${SPOTLIGHT:-未知}"
raw "mds/mdworker CPU%: $MDS_CPU"
raw "powermode: $(pmset -g custom 2>/dev/null | awk '/powermode/{printf \"%s \", $2}') hibernatemode: $(pmset -g 2>/dev/null | awk '/hibernatemode/{print $2}') optimize: $(defaults read org.unixnu.sheng.optimize applied 2>/dev/null || echo unset) dock: applied=$(defaults read org.unixnu.sheng.dock applied 2>/dev/null || echo unset) magnification=$(defaults read com.apple.dock magnification 2>/dev/null || echo unset) tilesize=$(defaults read com.apple.dock tilesize 2>/dev/null || echo unset) a11y: applied=$(defaults read org.unixnu.sheng.accessibility applied 2>/dev/null || echo unset) cursor=$(defaults read com.apple.universalaccess mouseDriverCursorSize 2>/dev/null || echo unset) scrollbars=$(defaults read NSGlobalDomain AppleShowScrollBars 2>/dev/null || echo unset)"
raw "一键远程: enabled=$(defaults read org.openremote enabled 2>/dev/null || echo unset) enabled-at=$(defaults read org.openremote enabled-at 2>/dev/null || echo 无) ssh-user=openremote(密码不进诊断) serial=$(ls /dev/cu.usbserial* /dev/cu.usbmodem* 2>/dev/null | tr '\n' ' ')"
raw "两种连接: USB串口=平板助手「USB串口状态」/remote.sh serial(只看状态) SSH+Tailscale=各自用自己的Tailscale账号(地址/密码不进诊断) 文档=docs/BOTH-CONNECT.md+docs/USB-SERIAL-FOR-AI.md"
raw "电量%: ${BATTERY:-未知}"
raw "charger_diag: ${CHARGER_DIAG:-无此字段}"
raw "charge_limit: ${CHARGE_LIMIT:-无此字段}"
raw "pmset: powernap=${PM_POWERNAP:-?} tcpkeepalive=${PM_TCPKEEPALIVE:-?} displaysleep=${PM_DISPLAYSLEEP:-?}"
raw "system_installd CPU%: $INSTALLD_CPU"
raw "温度: ${TEMP_LINE:-无}"
raw "显示lag: ${LAG_LINE:-无}"
raw "刷新率偏好: ${REFRESH_PREF}Hz（面板上限120，内核vsync=120锁定）"
AUDIO_PRESET=$(get defaults read org.unixnu.sheng.audio preset)
AUDIO_ENGINE=$(get defaults read org.unixnu.sheng.audio engineState)
raw "音效预设: ${AUDIO_PRESET:-movie}，引擎: ${AUDIO_ENGINE:-未运行}（on=EQ生效中/bypass-external=耳机蓝牙直通/off-auth=待授权原声直通，6扬声器48kHz）"
raw "显示模式: ${DISPLAY_MODES:-读不到}"
raw "charger type=${CHARGER_TYPE:-?} real=${CHARGER_REAL:-?} mv=${CHARGER_MV:-?} ma=${CHARGER_MA:-?}"
# 指纹（FPC1020 电源键侧边）：只读状态，绝不读模板内容
FP_SENSOR=$(get sysctl -n kern.unixnu_fingerprint)
FP_COUNT=$(get bioutil -c | sed -n 's/.*: \([0-9][0-9]*\) biometric.*/\1/p' | head -1)
FP_KEYMINT=missing; [ -f /private/var/ngpu/firmware/qcom/sm8550/sheng/keymint.mbn ] && FP_KEYMINT=present
FP_FPC=missing; [ -f /private/var/ngpu/firmware/qcom/sm8550/sheng/fpcsheng.mbn ] && FP_FPC=present
FP_PAM_TID=no; grep -q pam_tid /etc/pam.d/sudo_local 2>/dev/null && FP_PAM_TID=yes
raw "fingerprint: sensor=${FP_SENSOR:-none} templates=${FP_COUNT:-unknown} keymint=$FP_KEYMINT fpcsheng=$FP_FPC pam_tid=$FP_PAM_TID"
raw "占用最高的进程:"
raw "$TOPCPU"

# --- 大白话判断 -------------------------------------------------------------
# 整数比较前把小数截断
swap_int=$(printf '%s' "$SWAP_USED" | cut -d. -f1); swap_int=${swap_int:-0}
case "$swap_int" in *[!0-9]*) swap_int=0;; esac
case "$MDS_CPU" in *[!0-9]*) MDS_CPU=0;; esac

CONCLUSION=""
case "$INSTALLD_CPU" in *[!0-9]*) INSTALLD_CPU=0;; esac
if [ "$INSTALLD_CPU" -ge 50 ]; then
  CONCLUSION="$CONCLUSION
• 系统正在首次安装/校验（system_installd 占 ${INSTALLD_CPU}%），这是新装后常见的卡。插电放 30-60 分钟等它跑完，不要杀进程、不要关机。"
fi
if [ "$MDS_CPU" -ge 50 ]; then
  CONCLUSION="$CONCLUSION
• 系统正在后台建搜索索引（Spotlight），这是新装/更新后常见的卡，跑完自己会好。先插上充电器放着别关机，等它跑完。"
fi
if [ -n "${THERMAL:-}" ] && [ "$THERMAL" -ge 1 ] 2>/dev/null; then
  CONCLUSION="$CONCLUSION
• 平板发热降速了。把保护壳摘掉、放凉一点、别边充电边玩大游戏，凉下来就不卡了。"
fi
if [ "$swap_int" -ge 1024 ]; then
  CONCLUSION="$CONCLUSION
• 内存不够用了，系统在用硬盘当内存，所以卡。关掉不用了的应用，或者重启一次平板。"
fi
if [ -n "${MEM_PRESSURE:-}" ] && [ "$MEM_PRESSURE" -ge 2 ] 2>/dev/null; then
  CONCLUSION="$CONCLUSION
• 内存压力大。关掉几个应用再试。"
fi
# --- 充电结论 ---------------------------------------------------------------
case "${CHARGE_LIMIT:-}" in ''|*[!0-9]*) CHARGE_LIMIT_NUM=0;; *) CHARGE_LIMIT_NUM=$CHARGE_LIMIT;; esac
case "${BATTERY:-}" in ''|*[!0-9]*) BATTERY_NUM=-1;; *) BATTERY_NUM=$BATTERY;; esac
CHARGE_STATE="未知（这个版本系统没有充电诊断字段）"
if [ -n "${CHARGER_ON:-}" ]; then
  if [ "$CHARGER_ON" = "1" ]; then
    CHARGE_STATE="插着充电器"
  else
    CHARGE_STATE="没插充电器（或充电器没在供电）"
  fi
fi
if [ "$CHARGE_LIMIT_NUM" -ne 0 ]; then
  CONCLUSION="$CONCLUSION
• ⚠️ 开了充电上限：充到 ${CHARGE_LIMIT_NUM}% 就停充、不再往上充，这是保护电池的设置，不是坏了。想充满到 100%，在终端运行这一行关掉它：sudo sysctl -w kern.unixnu_charge_limit=0"
  if [ "$BATTERY_NUM" -ge "$CHARGE_LIMIT_NUM" ] && [ "${CHARGER_ON:-}" = "1" ]; then
    CONCLUSION="$CONCLUSION
• 现在电量已经到上限了，所以插着充电器也不涨电量，正常现象。"
  fi
fi
# “没在充电”要有证据：内核诊断 on!=1，或 pmset 明说 discharging；
# 两样都读不到时不乱下结论。
NOT_CHARGING=0
if [ -n "${CHARGER_ON:-}" ] && [ "$CHARGER_ON" != "1" ]; then NOT_CHARGING=1; fi
case "${PMSET_BATT:-}" in *discharging*) NOT_CHARGING=1;; esac
if [ "$NOT_CHARGING" = "1" ] && [ "$BATTERY_NUM" -ge 0 ] && [ "$BATTERY_NUM" -lt 20 ]; then
  CONCLUSION="$CONCLUSION
• 电量只剩 ${BATTERY_NUM}%，而且没在充电。检查一下充电线有没有插紧、充电头有没有电。"
fi
if [ -z "${CHARGER_DIAG:-}" ]; then
  CONCLUSION="$CONCLUSION
• 这个版本系统读不到充电诊断细节（旧版本没有这个字段），充电这项先跳过，不代表充电有问题。"
fi
# 充电类型人话：1=SDP电脑口 2=DCP 3=CDP 5=Type-C电流 6=PD 7=PD_DRP 8=PD_PPS
case "${CHARGER_ON:-}:${CHARGER_REAL:-}" in
  1:6|1:7|1:8)
    case "${CHARGER_MV:-}" in ''|*[!0-9]*) CHARGER_MV_NUM=0 ;; *) CHARGER_MV_NUM=$CHARGER_MV ;; esac
    if [ "$CHARGER_MV_NUM" -gt 5000 ]; then
      CONCLUSION="$CONCLUSION
• 快充协议已谈上（PD，${CHARGER_MV:-?}mV/${CHARGER_MA:-?}mA）。"
    else
      CONCLUSION="$CONCLUSION
• ⚠️ 协议字段像 PD（real=${CHARGER_REAL:-?}）但电压没上去（${CHARGER_MV:-?}mV），按慢充排查：拔线等10秒翻面重插，原装120W头+原装线直连；还不行带 log-power=1 日志报上游，不要乱改充电参数。"
    fi ;;
  1:1|1:2|1:3|1:4|1:5) CONCLUSION="$CONCLUSION
• ⚠️ 没谈上快充：充电源被认成慢充口（type=${CHARGER_TYPE:-?} real=${CHARGER_REAL:-?}，${CHARGER_MV:-?}mV/${CHARGER_MA:-?}mA，约5V慢充）。原装120W头+原装线直连仍这样的话：拔线等10秒翻面重插触发重新识别；还不行就是UCSI/PD时序问题，把本报告发给帮你的人，带 log-power=1 的开机日志报上游，不要乱改充电参数。" ;;
esac
# 待机耗电：powernap/tcpkeepalive 开着会在熄屏时后台唤醒联网，掉电快；
# displaysleep=0 是屏幕永不熄灭，也费电。
if [ "${PM_POWERNAP:-}" = "1" ] || [ "${PM_TCPKEEPALIVE:-}" = "1" ]; then
  CONCLUSION="$CONCLUSION
• 熄屏后台唤醒还开着（powernap=${PM_POWERNAP:-?}、tcpkeepalive=${PM_TCPKEEPALIVE:-?}），待机时可能掉电快。运行 macos-first-setup.sh 的省电段可以关掉，或手动：sudo pmset -a powernap 0 和 sudo pmset -a tcpkeepalive 0"
fi
if [ "${PM_DISPLAYSLEEP:-}" = "0" ]; then
  CONCLUSION="$CONCLUSION
• 屏幕设置成永不熄灭，很费电也容易发热。建议改成几分钟自动熄屏：sudo pmset -a displaysleep 5"
fi

if [ "$REFRESH_PREF" -lt 120 ]; then
  CONCLUSION="$CONCLUSION
• 刷新率偏好是 ${REFRESH_PREF}Hz（省电档）。想最流畅切回120Hz：平板助手点「刷新率」，或运行 refresh.sh 120。面板上限120Hz，144Hz是别的平板的规格，本机硬超会花屏/烧屏，不做。"
else
  CONCLUSION="$CONCLUSION
• 刷新率已锁定本机最高档120Hz（面板上限，内核vsync-fixed=1）。"
fi
if [ "$FP_KEYMINT" = "missing" ] || [ "$FP_FPC" = "missing" ]; then
  CONCLUSION="$CONCLUSION
• ⚠️ 指纹固件缺失（keymint=$FP_KEYMINT fpcsheng=$FP_FPC）：录指纹会失败。这是构建提取顺序问题，修构建或把自有固件包的 .mbn 放到 /private/var/ngpu/firmware/qcom/sm8550/sheng/（root:wheel 0644）。"
elif [ -z "${FP_SENSOR:-}" ]; then
  CONCLUSION="$CONCLUSION
• 指纹传感器内核没报到：确认刷的是带 fingerprint=1 的最新版。"
elif [ "${FP_COUNT:-0}" = "0" ]; then
  CONCLUSION="$CONCLUSION
• 指纹硬件正常但还没录：系统设置 > Touch ID 与密码 > 添加指纹，手指轻触电源键录入。无 Secure Enclave，Apple Pay 不可用，指纹用于解锁/授权。"
else
  CONCLUSION="$CONCLUSION
• 指纹正常：已录 ${FP_COUNT} 个（电源键 FPC1020），可用于解锁/授权/sudo。"
fi
if [ -z "$CONCLUSION" ]; then
  CONCLUSION="
• 没发现索引、发热、内存、充电这几类问题。如果拖窗口或滑 Dock 时卡，那是官方已知的显示驱动问题，还没完全修好，不是你弄坏的。把这个报告发给帮你的人确认。"
fi

# 先把完整报告拼好再保存；保存成功才说已保存，失败如实说，不假装。
print_report() {
  say "========== 诊断结论 =========="
  if [ "$UP_HOURS" = "未知" ]; then say "开机时长：系统没报准"; else say "开机时长：约 $UP_HOURS 小时"; fi
  say "电量：${BATTERY:-未知}%，充电状态：$CHARGE_STATE，充电上限：${CHARGE_LIMIT:-未知}（0=没开）"
  say "可用内存：约 $free_gib GiB，硬盘当内存用了 ${SWAP_USED} MB"
# 冲突检查：低电量模式(powermode=1)与120Hz/音效实时处理叠加会卡
POWERMODES=$(pmset -g custom 2>/dev/null | awk '/powermode/{printf "%s ", $2}')
case "$POWERMODES" in *1*) say "• 低电量模式开着：会限性能、可能降刷新率，与120Hz锁定冲突，感觉卡先关它：sudo pmset -b powermode 0";; esac
swap_total_mb=$(printf '%s' "$SWAP" | sed -n 's/.*total = \([0-9.]*\)M.*/\1/p' | cut -d. -f1); swap_total_mb=${swap_total_mb:-0}
case "$swap_total_mb" in *[!0-9]*) swap_total_mb=0;; esac
if [ "$swap_total_mb" -eq 0 ]; then
  say "• swap 还没启用（硬盘当内存 total=0）：内存满时应用可能被杀。跑 sheng-tools/oppo-adapt/swap.sh enable 开启（约900GiB磁盘，动态上限 32GiB 按需增长）。"
else
  say "• swap 已启用：总量约 ${swap_total_mb} MB，动态管理正常。"
fi
  say "刷新率：${REFRESH_PREF}Hz（本机面板上限120Hz，已锁定最高档）"
  say "双系统：安卓128GiB与macOS约821GiB互不碰数据；指纹两边各录；安卓升级前先看 native-compat.sh ota-check"
  say "$CONCLUSION"
}
REPORT_SAVED=""
if [ -n "$TMP" ]; then
  FULL_REPORT="$TMP/sheng-doctor-report.txt"
  if { print_report; printf '\n'; cat "$RAW"; } > "$FULL_REPORT" 2>/dev/null; then
    cat "$FULL_REPORT"
    mkdir -p "$HOME/Desktop" 2>/dev/null || true
    # 报告路径是符号链接时拒绝跟随写入（防截断链接指向的文件）
    if [ -L "$REPORT" ]; then
      say "桌面报告路径是符号链接，为安全起见不往那里写。"
    elif cp "$FULL_REPORT" "$REPORT" 2>/dev/null; then
      REPORT_SAVED="$REPORT"
    elif cp "$FULL_REPORT" "$HOME/sheng-诊断报告.txt" 2>/dev/null; then
      REPORT_SAVED="$HOME/sheng-诊断报告.txt"
      say ""
      say "桌面没能保存，报告改存到了主目录：$REPORT_SAVED"
    fi
  else
    print_report
  fi
else
  # 没有临时目录时直接边显示边写桌面，tee 失败就如实报告。
  if [ -L "$REPORT" ]; then
    print_report
    say "桌面报告路径是符号链接，为安全起见不往那里写。"
  else
    print_report | tee "$REPORT" && REPORT_SAVED="$REPORT"
  fi
fi
say ""
if [ -n "$REPORT_SAVED" ]; then
  say "报告已保存到：$REPORT_SAVED"
  say "把这个文件发给帮你的人就行。里面不含密码；含进程名和充电信息，介意的话先自己看一遍再发。桌面若开了 iCloud 同步，报告可能同步到云端。"
else
  say "⚠️ 报告没能保存成文件（桌面和主目录都写不进去，可能是空间满了或权限问题）。"
  say "上面的诊断结论还在屏幕上，先截图或复制下来发给帮你的人；腾点空间后再运行一次本脚本。"
fi
