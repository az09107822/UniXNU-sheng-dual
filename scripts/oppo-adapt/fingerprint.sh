#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# fingerprint.sh — 小米平板 6S Pro 指纹（电源键侧边 FPC1020）状态/录入入口/授权开关
# 驱动链（上游 UniXNU-sheng 已实现）：fingerprint=1 内核开关 + NativeTouchID /
# sheng-biometricd + QSEE TA（fpcsheng.mbn/keymint.mbn，构建时从自有固件提取）。
# 本脚本只做状态报告、打开系统设置录入页、bioutil 开关与 sudo pam_tid 开关；
# 绝不读取/导出/上传指纹模板，绝不联网。模板只存本机
# /var/db/sheng-fp 与 /private/var/db/sheng-touchid（系统管理，勿手动改）。
# 用法：fingerprint.sh [status|enroll|enable-sudo|disable-sudo|unlock-on|unlock-off]
set -u

FW_DIR=/private/var/ngpu/firmware/qcom/sm8550/sheng
PAM_SUDO_LOCAL=/etc/pam.d/sudo_local
PAM_TID_LINE='auth       sufficient     pam_tid.so'

sensor_line() { sysctl -n kern.unixnu_fingerprint 2>/dev/null || echo ""; }
template_count() {
  # bioutil -c 输出形如 "User 501: 2 biometric template(s)"，只取数字
  bioutil -c 2>/dev/null | sed -n 's/.*: \([0-9][0-9]*\) biometric.*/\1/p' | head -1
}

status() {
  FP_RC=0
  SENSOR=$(sensor_line)
  if [ -n "$SENSOR" ]; then
    echo "指纹传感器：内核已报到（$SENSOR）"
    case "$SENSOR" in
      *fpc1020*) echo "传感器型号：FPC1020（电源键侧边指纹）" ;;
    esac
  else
    echo "指纹传感器：内核没报到。确认构建带 fingerprint=1，且刷的是最新版。"
    FP_RC=1
  fi
  for ta in fpcsheng.mbn keymint.mbn; do
    if [ -f "$FW_DIR/$ta" ]; then
      echo "指纹固件 $ta：已就位（只查存在，不读内容）"
    else
      echo "⚠️ 指纹固件 $ta 缺失：录入会失败（enroll setup failed rc=5）。"
      FP_RC=1
      echo "   这是 CI 提取顺序问题，需构建时 stage 在 extract 之后并设 UNIXNU_REQUIRE_FINGERPRINT_TA=1；"
      echo "   临时修复：把自有固件包里的 $ta 放到 $FW_DIR/（root:wheel 0644），不用重启。"
    fi
  done
  if pgrep -x sheng-biometricd >/dev/null 2>&1 || pgrep -x biometrickitd >/dev/null 2>&1; then
    echo "指纹服务：运行中"
  else
    echo "指纹服务：没看到进程（录入前系统可能按需拉起；一直没有就重跑诊断报告）"
  fi
  COUNT=$(template_count)
  case "${COUNT:-}" in ''|*[!0-9]*) COUNT="未知";; esac
  echo "已录入指纹：$COUNT 个"
  if [ "$COUNT" = "0" ]; then
    echo "还没录指纹：运行 fingerprint.sh enroll 打开系统设置，点「添加指纹」，"
    echo "手指反复轻触电源键（指纹在电源键上）直到录完。"
  fi
  echo "解锁开关（bioutil）：$(bioutil -r 2>/dev/null | grep -i unlock || echo 读不到)"
  if [ -f "$PAM_SUDO_LOCAL" ] && grep -q 'pam_tid' "$PAM_SUDO_LOCAL" 2>/dev/null; then
    echo "sudo 指纹授权：已开（pam_tid 在 sudo_local）"
  else
    echo "sudo 指纹授权：未开。fingerprint.sh enable-sudo 可开（账号已免密码时非必需）。"
  fi
  echo "边界：无 Secure Enclave，Apple Pay/Touch ID 支付不可用；指纹用于解锁/授权/sudo。"
  return $FP_RC
}

enroll() {
  echo "打开系统设置「Touch ID 与密码」，点「添加指纹」。"
  echo "指纹传感器在电源键上：按提示反复轻触电源键，不要长按（长按是关机菜单）。"
  open "x-apple.systempreferences:com.apple.TouchID-Settings.extension" 2>/dev/null \
    || open "x-apple.systempreferences:com.apple.preference.security" 2>/dev/null \
    || open -a "System Settings" 2>/dev/null \
    || { echo "没能自动打开系统设置，请手动打开：系统设置 > Touch ID 与密码 > 添加指纹。" >&2; return 1; }
}

enable_sudo() {
  # 只写 sudo_local（系统更新不覆盖），写前备份、写后读回校验；失败不留半成品。
  if ! grep -q 'include.*sudo_local' /etc/pam.d/sudo 2>/dev/null; then
    echo "⚠️ /etc/pam.d/sudo 没有 include sudo_local（旧系统），不改 PAM，怕锁死 sudo。" >&2
    return 1
  fi
  if [ -f "$PAM_SUDO_LOCAL" ] && grep -q 'pam_tid' "$PAM_SUDO_LOCAL" 2>/dev/null; then
    echo "sudo 指纹授权已开，不用重复改。"; return 0
  fi
  TMP=$(mktemp "${TMPDIR:-/tmp}/sudo_local.XXXXXX") || return 1
  {
    echo "# sudo_local: local config file which survives system update and is included for sudo"
    [ -f "$PAM_SUDO_LOCAL" ] && grep -v 'pam_tid' "$PAM_SUDO_LOCAL" | grep -v '^# sudo_local' || true
    echo "$PAM_TID_LINE"
  } > "$TMP"
  if sudo install -o root -g wheel -m 0644 "$TMP" "$PAM_SUDO_LOCAL" 2>/dev/null \
     && grep -q 'pam_tid' "$PAM_SUDO_LOCAL" 2>/dev/null; then
    rm -f "$TMP"
    echo "sudo 指纹授权已开：以后 sudo 先摸电源键指纹，失败自动回退密码。"
  else
    rm -f "$TMP"
    echo "⚠️ 没写成功（权限问题），sudo 保持原样不影响使用。" >&2
    return 1
  fi
}

disable_sudo() {
  [ -f "$PAM_SUDO_LOCAL" ] || { echo "sudo 指纹授权本来就没开。"; return 0; }
  TMP=$(mktemp "${TMPDIR:-/tmp}/sudo_local.XXXXXX") || return 1
  grep -v 'pam_tid' "$PAM_SUDO_LOCAL" > "$TMP" || true
  if sudo install -o root -g wheel -m 0644 "$TMP" "$PAM_SUDO_LOCAL" 2>/dev/null; then
    rm -f "$TMP"; echo "sudo 指纹授权已关，sudo 回到密码（免密码账号不受影响）。"
  else
    rm -f "$TMP"; echo "⚠️ 没改成功，保持原样。" >&2; return 1
  fi
}

case "${1:-status}" in
  status) status ;;
  enroll) enroll ;;
  enable-sudo) enable_sudo ;;
  disable-sudo) disable_sudo ;;
  unlock-on) bioutil -w -u 1 2>/dev/null && echo "指纹解锁已开（需已录指纹；锁屏密码开关另见系统设置）。" || { echo "没改成功，先录指纹再试。" >&2; exit 1; } ;;
  unlock-off) bioutil -w -u 0 2>/dev/null && echo "指纹解锁已关。" || { echo "没改成功。" >&2; exit 1; } ;;
  *) echo "用法：fingerprint.sh [status|enroll|enable-sudo|disable-sudo|unlock-on|unlock-off]" >&2; exit 2 ;;
esac
