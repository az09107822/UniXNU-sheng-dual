#!/bin/sh
# 原生 HyperOS 双系统兼容助手（小米平板 6S Pro）
# 只做安全的事：查状态、同步时间、建共享交换文件夹、OTA 前提醒。
# 绝不碰 userdata 分区，绝不格式化 esp，绝不改安卓数据。
set -u
CMD="${1:-status}"

esp_vol() {
  # 只认卷标正好 SHENGESP 的卷
  for v in /Volumes/SHENGESP; do
    [ -d "$v" ] && { echo "$v"; return 0; }
  done
  return 1
}

case "$CMD" in
  status)
    echo "双系统原生兼容状态："
    echo "- 安卓 HyperOS：128GiB 独立分区，macOS 不碰它的数据"
    echo "- macOS：约 821GiB 独立分区，安卓不碰它的数据"
    echo "- 开机菜单 esp：约 2GiB，两边共用，只放引导"
    if V=$(esp_vol); then echo "- esp 已挂载：$V（共享交换文件夹可用）";
    else echo "- esp 未挂载：共享交换暂不可用，可用局域网快传代替"; fi
    echo "- 时区：$(date +%Z 2>/dev/null || echo 未知)  时间：$(date '+%Y-%m-%d %H:%M' 2>/dev/null)"
    echo "- 指纹：两边各录各的，模板不互通（安全设计）"
    echo "- 充电：安卓 120W 快充，macOS PD 快充，互不影响"
    ;;
  time)
    # 时间同步：时区上海 + 网络对时，避免切系统时间乱
    # 需要管理员时用 sudo -n 尝试，失败大声提示不卡死
    if sudo -n systemsetup -settimezone Asia/Shanghai >/dev/null 2>&1; then
      echo "时区已设为上海"
    else
      echo "时区没设成（需要管理员），去系统设置-通用-日期与时间手动选上海" >&2
    fi
    if sudo -n systemsetup -setusingnetworktime on >/dev/null 2>&1; then
      echo "网络自动对时已开，切系统后时间自动对齐"
    else
      echo "网络对时没开成，联网后系统一般会自动对时" >&2
    fi
    ;;
  shared)
    # 共享交换文件夹：放 esp 上，安卓和 mac 都能读写（FAT32，单文件<4GB）
    if V=$(esp_vol); then
      mkdir -p "$V/共享交换" 2>/dev/null || { echo "共享文件夹建不了（esp 只读？）" >&2; exit 1; }
      echo "共享交换文件夹：$V/共享交换"
      echo "把文件放这里，切到安卓后在文件管理里找 esp 分区就能拿。单文件别超 4GB。"
    else
      echo "esp 没挂载，共享交换用不了。代替办法：局域网快传，或重启选安卓前先用快传发。" >&2
      exit 1
    fi
    ;;
  ota-check)
    echo "安卓 HyperOS 升级（OTA）前必读："
    echo "1. OTA 可能覆盖开机引导，升完 macOS 菜单可能没了"
    echo "2. 升之前确认：电脑上有 esp/uefi 产物备份，能重新刷引导"
    echo "3. OTA 不会删 macOS 分区和安卓数据，但别在 OTA 时断电"
    echo "4. 升完若直进安卓没菜单：按 docs/一键安装.md 重新刷 boot_a 引导"
    echo "5. 不确定就先别升，问帮你的人"
    ;;
  *)
    echo "用法：native-compat.sh [status|time|shared|ota-check]" >&2; exit 1;;
esac
exit 0
