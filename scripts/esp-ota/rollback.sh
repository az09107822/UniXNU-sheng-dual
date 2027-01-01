#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
#
# rollback.sh -- abandon the OTA trial and restore the previous version.
#
# Swaps directories on the esp by rename:
#   EFI/UniXNU        (trial version)  -> EFI.next/UniXNU (kept for
#                                          inspection / a later retry)
#   EFI.prev/UniXNU   (old version)    -> EFI/UniXNU (active again)
# then writes EFI/boot-state with state=stable, attempts=0. The restored
# unixnu.toml is the old version's own file (no xnu-prev entry, old
# default), exactly as it was before prepare-next.sh ran.
#
# The EFI.prev copy is verified against its SHA-256 manifest before the
# swap; if verification fails nothing is moved.
#
# Usage:
#   sh rollback.sh [--yes] ESP_MOUNT
#
# Only renames files inside ESP_MOUNT. Never flashes anything, never
# touches userdata. See README.md in this folder.

set -u

OTA_SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck disable=SC1091
. "$OTA_SCRIPT_DIR/lib.sh"

OTA_YES=0
while [ $# -gt 0 ]; do
  case "$1" in
    --yes) OTA_YES=1; shift ;;
    --) shift; break ;;
    -*) ota_die "unknown option: $1 (usage: rollback.sh [--yes] ESP_MOUNT)" ;;
    *) break ;;
  esac
done
[ $# -eq 1 ] || ota_die "usage: rollback.sh [--yes] ESP_MOUNT"

ota_check_esp "$1"
ota_acquire_lock
ota_show_state
_marker_phase=$(ota_marker_phase)
if [ -n "$_marker_phase" ]; then
  ota_warn "interrupted OTA activation marker: phase=$_marker_phase; rollback is the recovery path, continuing"
  # Crash after prev was already swapped in but before stable was written:
  # prev is gone, active is the old version, trial parked in next. Just
  # finish the state write instead of demanding a prev that no longer exists.
  if [ "$_marker_phase" = "rollback-activating" ] && [ ! -f "$OTA_PREV/UniXNU/unixnu.toml" ] && [ -f "$OTA_ACTIVE/unixnu.toml" ]; then
    ota_state_write stable 0 2 xnu xnu-prev
    ota_marker_clear
    echo "Recovered interrupted rollback: state=stable. Unmount esp cleanly before rebooting."
    exit 0
  fi
fi

[ -f "$OTA_PREV/UniXNU/unixnu.toml" ] || \
  ota_die "$OTA_PREV/UniXNU/unixnu.toml not found; there is no previous version to roll back to."
if [ -e "$OTA_NEXT/UniXNU" ]; then
  ota_die "$OTA_NEXT/UniXNU already exists. Move or delete it by hand first (rollback parks the trial version there and will not overwrite it)."
fi

_cur_state=$(ota_state_classify)
case "$_cur_state" in
  stable)
    ota_warn "state=stable: no trial is in progress. Rolling back will still swap in EFI.prev (the version before the last OTA)."
    ;;
  none|unknown)
    # Rollback is the recovery path: a missing or garbled marker must
    # not block it. The swap below rewrites boot-state as stable.
    ota_warn "boot-state is $_cur_state; continuing anyway (rollback rewrites it as state=stable)."
    ;;
esac

echo
echo "Plan:"
echo "  verify $OTA_PREV/UniXNU against its SHA-256 manifest"
echo "  $OTA_ACTIVE (trial)  ->  $OTA_NEXT/UniXNU (kept, not deleted)"
echo "  $OTA_PREV/UniXNU (old)  ->  $OTA_ACTIVE (active again)"
echo "  $OTA_STATE -> state=stable, attempts=0"
echo "  NOT touched: userdata, unixnu root/Data partitions, boot_a, GPT"
echo
ota_confirm "Roll back to the previous version?"

if [ -f "$OTA_PREV/SHA256SUMS.txt" ]; then
  ota_info "Verifying EFI.prev against SHA256SUMS.txt"
  if ! ota_verify_manifest "$OTA_PREV/UniXNU" "$OTA_PREV/SHA256SUMS.txt"; then
    ota_die "EFI.prev failed SHA-256 verification; nothing was moved. The trial version is still active; xnu-prev in the menu may still work, or restore EFI from a known-good bundle by hand."
  fi
  echo "  EFI.prev verified."
else
  ota_warn "no $OTA_PREV/SHA256SUMS.txt; rolling back without hash verification"
  ota_confirm "Continue without verification?"
fi

mkdir -p "$OTA_NEXT" || ota_die "cannot create $OTA_NEXT"
ota_marker_write rollback-activating
mv "$OTA_ACTIVE" "$OTA_NEXT/UniXNU" || ota_die "could not park the trial version; nothing else was moved"
if ! mv "$OTA_PREV/UniXNU" "$OTA_ACTIVE"; then
  ota_warn "restoring EFI.prev failed; trying to put the trial version back"
  if mv "$OTA_NEXT/UniXNU" "$OTA_ACTIVE"; then
    ota_marker_clear
    ota_die "rollback failed and was undone; the trial version is still active and EFI.prev is intact."
  fi
  ota_die "rollback failed AND undo failed. DO NOT REBOOT. By hand: move $OTA_PREV/UniXNU to $OTA_ACTIVE (old version) or $OTA_NEXT/UniXNU to $OTA_ACTIVE (trial version)."
fi
# Keep the manifest with the parked trial for reference; EFI.prev itself
# is now empty and can go (the next prepare-next.sh recreates it).
if [ -f "$OTA_NEXT/SHA256SUMS.txt" ]; then
  : # manifest of the trial as staged; leave it where it is
fi
# Write state before removing EFI.prev; on failure retry once, then stop
# loudly and tell the user not to reboot (old version active but state
# still says trial would auto-fallback to a nonexistent xnu-prev).
if ! ( ota_state_write stable 0 2 xnu xnu-prev ); then
  ota_warn "boot-state write failed, retrying once"
  if ! ( ota_state_write stable 0 2 xnu xnu-prev ); then
    ota_die "boot-state write FAILED twice. DO NOT REBOOT. Old version is active at $OTA_ACTIVE but boot-state may still say trial. Fix $OTA_STATE by hand (state=stable) or re-run rollback.sh."
  fi
fi
ota_marker_clear
rm -rf "$OTA_PREV" || ota_warn "could not remove empty $OTA_PREV (harmless)"
ota_sync

echo
echo "Rolled back. The previous version is active again at $OTA_ACTIVE."
echo "The trial version is parked at $OTA_NEXT/UniXNU for inspection;"
echo "delete EFI.next by hand when you no longer need it."
echo "Unmount esp cleanly / sync before rebooting."
