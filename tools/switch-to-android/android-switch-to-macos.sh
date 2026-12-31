#!/system/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
#
# 安卓侧一键切 macOS（小米平板 6S Pro / sheng，HyperOS，需要 root）
#
# 机制：写 SPMI SDAM 0x7149 一次性标志（0xA2 = 下次进 macOS），
# pre-UEFI selector（firmware/selector/bootflag.h）开机时消费它
# 直进 macOS，之后自动恢复默认，不改任何分区文件。
# 安卓 root 后能通过 nvmem 节点访问 SDAM：找到 of_node 是
# sdam@7100 的 nvmem 设备，偏移 0x49（73）就是标志字节。
#
# 来源与许可证：标志编码、nvmem 定位、读-校验-写-读回的写法
# 抄写/适配自 Snapdragon8Elite-Hackintosh（mccding，仓库 MIT；
# 其 tooling/switch/bootflag.sh 与 firmware/selector/bootflag.h
# 标 BSD-2-Clause-Patent，本文件同为 BSD-2-Clause-Patent）。
# OPPO Pad Mini 的安卓侧 opd-switch 走 efisp SuperFb 槽位
# （与它的 BDS.efi 强耦合），sheng 没有这套东西，未采用；
# 只借鉴它「先只读体检、写后读回校验、失败不硬来」的纪律。
#
# 用法（root 终端 / Magisk / KernelSU 里执行）：
#   sh android-switch-to-macos.sh            写标志并重启进 macOS
#   sh android-switch-to-macos.sh --no-reboot 只写标志，不重启
#   sh android-switch-to-macos.sh show       只看现在标志是什么
#   sh android-switch-to-macos.sh clear      清掉一次性标志
#
# 安全纪律：
#   - 标志字节不是我们写的值（不是 0x00、也不是 0xA0|bits）
#     就拒绝写入，绝不覆盖别的程序的值；
#   - 写完必须读回对上才重启；对不上就停下报错、不重启；
#   - 只写这一个字节，不碰 esp 分区、不碰重启原因寄存器
#     （0x7148 是 ABL 的，别动）。
#
# 真机待验证：HyperOS root 后 sdam@7100 的 nvmem 节点是否存在、
# 是否可写、写 0xA2 后 selector 是否如预期直进 macOS。
# 验证前请先用 show 只读确认，再 --no-reboot 写一次读回，
# 最后才用默认的写+重启。没 root 时用开机菜单选，见 安卓切macOS.md。

OFF=73
# 测试/排查时可指定 nvmem 文件路径（正常不用设）
NVMEM_OVERRIDE="${SHENG_BOOTFLAG_NVMEM:-}"

is_byte() {
  case "$1" in
    0|[1-9]|[1-9][0-9]|[1-9][0-9][0-9]) [ "$1" -le 255 ] ;;
    *) return 1 ;;
  esac
}

# 是不是我们写的值：0x00，或 0xA0|bits 且两个一次性位不同时置
ours() {
  is_byte "$1" || return 1
  [ "$1" -eq 0 ] && return 0
  [ $(($1 & 248)) -eq 160 ] || return 1
  [ $(($1 & 3)) -ne 3 ]
}

# 请求作用在旧字节上得到的新字节；旧值不是我们的返回失败。
# once-macos 保留默认位（bit2），只把一次性位换成 macOS。
apply() {
  ours "$1" || return 1
  b=0; [ "$1" -ne 0 ] && b=$(($1 & 7))
  case "$2" in
    once-macos)   b=$(((b & 4) | 2)) ;;
    once-android) b=$(((b & 4) | 1)) ;;
    clear)        b=$((b & 4)) ;;
    *) return 1 ;;
  esac
  [ "$b" -eq 0 ] && echo 0 || echo $((160 | b))
}

describe() {
  if ! ours "$1"; then
    echo "标志是 $(printf '0x%02x' "$1")，不是我们写的值，不会动它（开机默认进 macOS）"
    return
  fi
  d="macOS"; [ "$1" -ne 0 ] && [ $(($1 & 4)) -ne 0 ] && d="安卓"
  o="无"; [ "$1" -ne 0 ] && { [ $(($1 & 1)) -ne 0 ] && o="安卓"; [ $(($1 & 2)) -ne 0 ] && o="macOS"; }
  echo "标志 $(printf '0x%02x' "$1")：默认进 $d，下次一次性进：$o"
}

nvmem() {
  if [ -n "$NVMEM_OVERRIDE" ]; then echo "$NVMEM_OVERRIDE"; return 0; fi
  for d in /sys/bus/nvmem/devices/*; do
    case "$(readlink -f "$d/of_node" 2>/dev/null)" in
      *sdam@7100) echo "$d/nvmem"; return 0 ;;
    esac
  done
  return 1
}

rd() {
  f=$(nvmem) || { echo "没找到 sdam@7100 的 nvmem 节点（需要 root？这台机器可能没暴露）" >&2; return 1; }
  [ -f "$f" ] || { echo "nvmem 节点 $f 不存在" >&2; return 1; }
  # dd 失败时塞入标记，让结果必然不是合法字节，不会误判
  x=$({ dd if="$f" bs=1 skip=$OFF count=1 2>/dev/null || printf 'XX'; } | od -An -tu1 | tr -d ' \n')
  is_byte "$x" || { echo "标志读不出来" >&2; return 1; }
  echo "$x"
}

wrt() {
  f=$(nvmem) || return 1
  # 只写 sysfs nvmem 属性文件，绝不写块设备
  [ -f "$f" ] || return 1
  printf "\\$(printf '%03o' "$1")" | dd of="$f" bs=1 seek=$OFF count=1 conv=notrunc 2>/dev/null
}

main() {
  req="${1:-once-macos}"
  reboot=1
  case "$req" in
    --no-reboot) req="once-macos"; reboot=0 ;;
    show|clear|once-macos) [ "$req" = "once-macos" ] || reboot=0 ;;
    *)
      echo "用法: sh android-switch-to-macos.sh [--no-reboot|show|clear]" >&2
      return 64
      ;;
  esac

  if [ "$req" != "show" ] && [ -z "$NVMEM_OVERRIDE" ] && [ "$(id -u 2>/dev/null || echo 1)" -ne 0 ]; then
    echo "需要 root 才能写开机标志。没 root 时请正常重启，在开机菜单里选 macOS。" >&2
    return 10
  fi

  old=$(rd) || return 2
  if [ "$req" = "show" ]; then describe "$old"; return 0; fi

  new=$(apply "$old" "$req") || {
    echo "拒绝写入：$(describe "$old")" >&2
    return 3
  }
  if [ "$new" -ne "$old" ]; then
    wrt "$new" || { echo "写标志失败，没有改动，不重启。" >&2; return 4; }
    now=$(rd) || return 5
    [ "$now" = "$new" ] || {
      echo "写完读回对不上（读到 $now，想要 $new），不重启，请找人帮忙看。" >&2
      return 5
    }
  fi
  describe "$new"
  sync
  if [ "$reboot" -eq 1 ]; then
    echo "3 秒后重启进 macOS（按 Ctrl-C 取消重启，标志已写好，下次重启仍生效）…"
    sleep 3
    reboot
  elif [ "$req" = "clear" ]; then
    echo "一次性标志已清掉，下次重启按默认系统走。"
  else
    echo "标志已写好。下次重启会直进 macOS，之后自动恢复默认。"
  fi
}

main "$@"
