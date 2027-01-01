#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
#
# prepare-next.sh -- stage a new esp bundle as a *trial* (dual-slot OTA).
#
# What it does, in order (see README.md in this folder for the plain
# language version):
#   1. Backs up the current EFI/UniXNU to EFI.prev/UniXNU and verifies
#      the copy file-by-file with SHA-256.
#   2. Copies the new bundle to EFI.next/UniXNU, carries over the current
#      Data seed (data.dbr / scratch-data.img) and menu background so an
#      OTA can never silently swap the seed, injects an "xnu-prev"
#      fallback entry (the old kernel, booted from EFI.prev) into the new
#      unixnu.toml, and verifies the staged copy with SHA-256.
#   3. Activates the trial by renaming directories on the esp itself
#      (EFI.next/UniXNU -> EFI/UniXNU; no second copy, no partial-copy
#      window) and writes EFI/boot-state with state=trial, attempts=0.
#
# After this, reboot: the menu defaults to the new version. If it reaches
# the desktop, run promote.sh. If it fails to boot twice, the selector
# (patch-uefi-multiboot.py OTA guard) automatically defaults to the old
# version (xnu-prev) on the next boot; rollback.sh restores EFI.prev
# fully by hand at any time.
#
# Usage:
#   sh prepare-next.sh [--yes] ESP_MOUNT NEW_BUNDLE_DIR
#
#   ESP_MOUNT       mounted esp partition root (contains EFI/UniXNU/)
#   NEW_BUNDLE_DIR  new esp-bundle directory; may contain EFI/UniXNU/,
#                   UniXNU/, or unixnu.toml directly.
#
# Runs anywhere POSIX sh runs: Linux/macOS computer with esp mounted,
# TWRP / Android root shell with esp mounted. It only copies files inside
# ESP_MOUNT. It never flashes anything and never touches userdata.
#
# Credit: dual-slot next/promote flow adapted from OPPO Pad Mini
# prepare_esp_upgrade.py (BSD-2-Clause-Patent); two-failure automatic
# fallback idea from Snapdragon8Elite-Hackintosh BootGuard (MIT).
# Ideas only; no code copied verbatim. See lib.sh header.

set -u

OTA_SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck disable=SC1091
. "$OTA_SCRIPT_DIR/lib.sh"

OTA_YES=0
while [ $# -gt 0 ]; do
  case "$1" in
    --yes) OTA_YES=1; shift ;;
    --) shift; break ;;
    -*) ota_die "unknown option: $1 (usage: prepare-next.sh [--yes] ESP_MOUNT NEW_BUNDLE_DIR)" ;;
    *) break ;;
  esac
done
[ $# -eq 2 ] || ota_die "usage: prepare-next.sh [--yes] ESP_MOUNT NEW_BUNDLE_DIR"
ESP_MOUNT=$1
NEW_BUNDLE=$2

ota_check_esp "$ESP_MOUNT"
ota_acquire_lock
if [ -n "$(ota_marker_phase)" ]; then
  ota_die "interrupted OTA activation marker present (phase=$(ota_marker_phase)). Run rollback.sh to restore EFI.prev, or inspect esp by hand. Refusing to prepare on top of it."
fi

# Resolve the new bundle's UniXNU directory.
if [ -f "$NEW_BUNDLE/EFI/UniXNU/unixnu.toml" ]; then
  NEW_UNIXNU="$NEW_BUNDLE/EFI/UniXNU"
elif [ -f "$NEW_BUNDLE/UniXNU/unixnu.toml" ]; then
  NEW_UNIXNU="$NEW_BUNDLE/UniXNU"
elif [ -f "$NEW_BUNDLE/unixnu.toml" ]; then
  NEW_UNIXNU="$NEW_BUNDLE"
else
  ota_die "new bundle not found: $NEW_BUNDLE must contain EFI/UniXNU/unixnu.toml (or UniXNU/, or unixnu.toml directly)"
fi
[ -f "$NEW_UNIXNU/Payloads/kernel.macho" ] || \
  ota_die "$NEW_UNIXNU/Payloads/kernel.macho missing; this does not look like a complete esp bundle"

# Refuse to start a second trial on top of an unfinished one. The
# shared classifier normalises the marker (CRLF, padding, whitespace),
# so a hand-edited "state = trial" cannot slip past this check, and an
# unrecognised marker stops us instead of being silently overwritten.
_cur_state=$(ota_state_classify)
case "$_cur_state" in
  trial)
    ota_show_state
    ota_die "an OTA trial is already in progress. Run promote.sh (new version works) or rollback.sh (go back) before preparing another update."
    ;;
  unknown)
    ota_show_state
    ota_die "unrecognised boot-state in $OTA_STATE; refusing to guess. Inspect it by hand (or delete it if you are sure no trial is in progress) before preparing another update."
    ;;
esac

# The trial default entry is the new bundle's id="xnu"; the fallback entry
# is cloned from the current id="xnu". Both must exist and neither may
# carry a Data-erasing data-reset argument. The whole new bundle is
# scanned (every toml entry, every text file, every file name) for
# data-reset / erase-data markers before anything on the esp is touched.
ota_toml_check_no_data_reset "$OTA_ACTIVE/unixnu.toml" xnu
ota_toml_check_no_data_reset "$NEW_UNIXNU/unixnu.toml" xnu
ota_scan_data_reset_bundle "$NEW_UNIXNU"
if [ "$(ota_toml_count_entry_id "$NEW_UNIXNU/unixnu.toml" xnu)" != "1" ]; then
  ota_die "new bundle unixnu.toml must contain exactly one entry id=\"xnu\". Refusing to guess."
fi
if [ "$(ota_toml_count_entry_id "$OTA_ACTIVE/unixnu.toml" xnu)" != "1" ]; then
  ota_die "current unixnu.toml must contain exactly one entry id=\"xnu\" to clone as xnu-prev. Refusing to guess."
fi
if [ "$(ota_toml_count_entry_id "$NEW_UNIXNU/unixnu.toml" xnu-prev)" != "0" ]; then
  echo "Note: new bundle already contains xnu-prev entr(ies); they will be"
  echo "      removed from the staged trial toml and replaced with a fresh"
  echo "      xnu-prev cloned from the current version (no duplicate ids)."
fi

# Build and validate the xnu-prev fallback entry now, before touching
# the esp: a clone of the *current* xnu entry, retargeted at EFI.prev.
# Absolute paths are honoured by UniXNULib (UniXNUNormalizePath treats a
# leading / as volume-absolute), and the kernel's companion files
# (.adt/.vroot/.trustcache/.gpuaddon) are resolved next to kernel.macho,
# i.e. the old ones in EFI.prev. Note: [[driver]] entries
# (DarwinBoot.efi) stay the new bundle's; see README risk notes.
# Any rewrite failure stops here (S17): a trial whose fallback still
# points at the new kernel must never be activated.
_prev_block=$(ota_toml_entry_block "$OTA_ACTIVE/unixnu.toml" xnu)
[ -n "$_prev_block" ] || ota_die "could not read current xnu entry from $OTA_ACTIVE/unixnu.toml"
_prev_entry=$(printf '%s\n' "$_prev_block" | sed \
  -e 's/^\([[:space:]]*id[[:space:]]*=[[:space:]]*\)"xnu"/\1"xnu-prev"/' \
  -e "s/^\([[:space:]]*id[[:space:]]*=[[:space:]]*\)'xnu'/\1\"xnu-prev\"/" \
  -e 's/^\([[:space:]]*title[[:space:]]*=[[:space:]]*"\)\(.*\)"$/\1\2 (prev, OTA fallback)"/' \
  -e 's|"Payloads/|"/EFI.prev/UniXNU/Payloads/|g' \
  -e "s|'Payloads/|'/EFI.prev/UniXNU/Payloads/|g" \
  -e 's|"/EFI/UniXNU/Payloads/|"/EFI.prev/UniXNU/Payloads/|g' \
  -e "s|'/EFI/UniXNU/Payloads/|'/EFI.prev/UniXNU/Payloads/|g") \
  || ota_die "could not build xnu-prev entry from current unixnu.toml; nothing was changed"
case "$_prev_entry" in
  *'id = "xnu-prev"'*|*'id="xnu-prev"'*) ;;
  *) ota_die "could not rewrite current xnu entry id to xnu-prev; nothing was changed. Check $OTA_ACTIVE/unixnu.toml by hand." ;;
esac
case "$_prev_entry" in
  *"/EFI.prev/UniXNU/Payloads/kernel.macho"*) ;;
  *) ota_die "xnu-prev kernel path was not rewritten to /EFI.prev/UniXNU/Payloads/kernel.macho (unexpected path layout in current unixnu.toml). Refusing to prepare a trial whose fallback may boot the new kernel; nothing was changed." ;;
esac
case "$_prev_entry" in
  *'"Payloads/'*|*"'Payloads/"*|*'"/EFI/UniXNU/Payloads/'*|*"'/EFI/UniXNU/Payloads/"*)
    ota_die "xnu-prev entry still contains a path into the new bundle (Payloads/ or /EFI/UniXNU/Payloads/). Refusing to prepare; nothing was changed." ;;
esac
if ! printf '%s\n' "$_prev_entry" | ota_scan_data_reset_stream "xnu-prev entry"; then
  ota_die "xnu-prev entry contains a data-reset marker. Refusing to prepare; nothing was changed."
fi

# Space check: we need room for one full backup (EFI.prev) plus one full
# staged copy (EFI.next). Activation is a rename, so no third copy.
_cur_kb=$(ota_dir_size_kb "$OTA_ACTIVE")
_new_kb=$(ota_dir_size_kb "$NEW_UNIXNU")
_free_kb=$(ota_free_kb "$OTA_ESP")
case "$_cur_kb$_new_kb$_free_kb" in
  *[!0-9]*|'') ota_warn "could not measure sizes/free space; continuing without the space check" ;;
  *)
    _need_kb=$((_cur_kb + _new_kb + 16384))
    echo "Sizes: current UniXNU ${_cur_kb} KiB, new UniXNU ${_new_kb} KiB, free on esp ${_free_kb} KiB, need about ${_need_kb} KiB"
    if [ "$_free_kb" -lt "$_need_kb" ]; then
      ota_die "not enough free space on esp for EFI.prev + EFI.next. Free space first (an old EFI.prev from a promoted update can be deleted with promote.sh --drop-prev)."
    fi
    ;;
esac

echo
echo "Plan:"
echo "  esp mount      : $OTA_ESP"
echo "  current (keep) : $OTA_ACTIVE  ->  backup at $OTA_PREV/UniXNU"
echo "  new bundle     : $NEW_UNIXNU  ->  staged at $OTA_NEXT/UniXNU, then renamed into place"
echo "  trial state    : $OTA_STATE (state=trial, attempts=0, max_failures=2)"
echo "  fallback entry : xnu-prev (old kernel from EFI.prev, in the trial menu)"
echo "  NOT touched    : userdata, unixnu root/Data partitions, boot_a, GPT"
echo
ota_show_state
ota_confirm "Prepare this OTA trial? The current version stays bootable as xnu-prev / EFI.prev."

# --- 1. Back up current EFI/UniXNU -> EFI.prev/UniXNU -----------------------
ota_info "Step 1/3: backing up current version to EFI.prev"
if [ -e "$OTA_PREV" ]; then
  ota_confirm "EFI.prev already exists (older backup). Replace it with a backup of the current version?"
  rm -rf "$OTA_PREV" || ota_die "could not remove old $OTA_PREV"
fi
mkdir -p "$OTA_PREV" || ota_die "cannot create $OTA_PREV"
cp -R "$OTA_ACTIVE" "$OTA_PREV/UniXNU" || {
  ota_warn "backup copy failed; removing the partial EFI.prev. The active version was not touched."
  rm -rf "$OTA_PREV"
  ota_die "backup failed; esp is unchanged and still boots the current version"
}
ota_sync
ota_manifest "$OTA_ACTIVE" "$OTA_PREV/SHA256SUMS.active.txt" || ota_die "could not hash current version"
if ! ota_verify_manifest "$OTA_PREV/UniXNU" "$OTA_PREV/SHA256SUMS.active.txt"; then
  ota_warn "backup verification failed; removing EFI.prev. The active version was not touched."
  rm -rf "$OTA_PREV"
  ota_die "backup does not match the current version; esp is unchanged"
fi
mv "$OTA_PREV/SHA256SUMS.active.txt" "$OTA_PREV/SHA256SUMS.txt"
echo "  backup verified: every file in EFI.prev matches the current version (SHA-256)"

# --- 2. Stage new bundle -> EFI.next/UniXNU ---------------------------------
ota_info "Step 2/3: staging new version into EFI.next"
if [ -e "$OTA_NEXT" ]; then
  ota_confirm "EFI.next already exists (leftover staging). Replace it?"
  rm -rf "$OTA_NEXT" || ota_die "could not remove old $OTA_NEXT"
fi
mkdir -p "$OTA_NEXT" || ota_die "cannot create $OTA_NEXT"
cp -R "$NEW_UNIXNU" "$OTA_NEXT/UniXNU" || {
  ota_warn "staging copy failed; removing partial EFI.next. Active version and EFI.prev backup are intact."
  rm -rf "$OTA_NEXT"
  ota_die "staging failed; esp still boots the current version"
}

# Carry over files that must survive an OTA even if the new bundle ships
# different ones: the Data seed (must match the already-initialised Data
# store; swapping it can force re-initialisation) and the menu background.
for _keep in "data.dbr" "Payloads/data.dbr" "Payloads/scratch-data.img" "background.bmp"; do
  if [ -f "$OTA_ACTIVE/$_keep" ]; then
    if [ -f "$OTA_NEXT/UniXNU/$_keep" ] && \
       [ "$(ota_sha256_file "$OTA_ACTIVE/$_keep")" != "$(ota_sha256_file "$OTA_NEXT/UniXNU/$_keep")" ]; then
      echo "  keeping current $_keep (new bundle's copy differs; OTA must not swap it)"
    fi
    mkdir -p "$OTA_NEXT/UniXNU/$(dirname "$_keep")"
    cp "$OTA_ACTIVE/$_keep" "$OTA_NEXT/UniXNU/$_keep" || ota_die "could not carry over $_keep"
  fi
done

# Inject the xnu-prev fallback entry into the staged unixnu.toml.
# First strip any xnu-prev entry the bundle already carried and let
# ota_toml_set_boot_keys delete old default/fallback/max_failures keys
# before inserting fresh ones, so the generated toml never contains
# duplicate ids or duplicate keys (S16). Every failure here removes
# EFI.next and stops before activation (S17): the active version and
# the EFI.prev backup stay intact and bootable.
_trial_toml="$OTA_NEXT/UniXNU/unixnu.toml"
_stage_fail() {
  rm -rf "$OTA_NEXT"
  ota_die "$1 Trial was NOT activated; the active version and EFI.prev backup are intact."
}
ota_toml_strip_entry "$_trial_toml" xnu-prev \
  || _stage_fail "could not remove old xnu-prev entry from staged unixnu.toml."
{
  cat "$_trial_toml"
  echo
  echo "# Added by scripts/esp-ota/prepare-next.sh: previous version, kept"
  echo "# bootable during the OTA trial. Removed on the next prepare."
  printf '%s\n' "$_prev_entry"
} > "$_trial_toml.ota-tmp" || _stage_fail "cannot write trial unixnu.toml."
mv "$_trial_toml.ota-tmp" "$_trial_toml" || _stage_fail "cannot install trial unixnu.toml."

# Record the trial in [boot] too (fallback/max_failures are ignored by
# older UniXNULib, read by newer BootGuard-style loaders; the selector
# patch in this repo counts via EFI/boot-state, which is authoritative).
# Old copies of these keys are deleted first: exactly one each remains,
# and the trial default is the new xnu entry.
ota_toml_set_boot_keys "$_trial_toml" \
  || _stage_fail "could not set [boot] default/fallback/max_failures in trial unixnu.toml."

# Verify the generated toml before it can be activated: exactly one xnu
# and one xnu-prev, no duplicate keys/tables, no data-reset marker.
if [ "$(ota_toml_count_entry_id "$_trial_toml" xnu)" != "1" ] || \
   [ "$(ota_toml_count_entry_id "$_trial_toml" xnu-prev)" != "1" ]; then
  _stage_fail "trial unixnu.toml does not contain exactly one xnu and one xnu-prev entry."
fi
ota_toml_check_no_duplicate_keys "$_trial_toml" \
  || _stage_fail "trial unixnu.toml contains duplicate keys/tables (see above)."
if ! ota_scan_data_reset_stream "$_trial_toml" < "$_trial_toml"; then
  _stage_fail "trial unixnu.toml contains a data-reset marker (see above)."
fi
case "$(ota_toml_entry_block "$_trial_toml" xnu-prev)" in
  *"/EFI.prev/UniXNU/Payloads/kernel.macho"*) ;;
  *) _stage_fail "staged xnu-prev entry does not point at /EFI.prev/UniXNU/Payloads/kernel.macho." ;;
esac

ota_sync
# manifest 与源 bundle 比对（不是自生成自验）：先对源目录生成清单，
# 再拿它验 staged 拷贝；carry-over 覆盖过的文件（data.dbr/background）
# 期望值是当前 active 的，单独校验，清单里剔除这几行。
ota_manifest "$NEW_UNIXNU" "$OTA_NEXT/SHA256SUMS.src.txt" || ota_die "could not hash source bundle"
grep -v -E '  (data\.dbr|Payloads/data\.dbr|Payloads/scratch-data\.img|background\.bmp|unixnu\.toml)$' \
  "$OTA_NEXT/SHA256SUMS.src.txt" > "$OTA_NEXT/SHA256SUMS.txt" || true
if ! ota_verify_manifest "$OTA_NEXT/UniXNU" "$OTA_NEXT/SHA256SUMS.txt"; then
  ota_warn "staged copy failed SHA-256 verification; removing EFI.next. Active version and EFI.prev are intact."
  rm -rf "$OTA_NEXT"
  ota_die "staging verification failed; esp still boots the current version"
fi
echo "  staged copy verified (SHA-256), trial menu includes xnu-prev"

# --- 3. Activate by rename + write boot-state -------------------------------
ota_info "Step 3/3: activating the trial (rename on esp, then boot-state)"
ota_confirm "Activate the new version as a trial now? Next reboot defaults to it; xnu-prev stays in the menu."

_old_tmp="$OTA_EFI/UniXNU.old-ota"
if [ -e "$_old_tmp" ]; then
  ota_die "$_old_tmp already exists (leftover from an interrupted OTA). Inspect it by hand; refusing to guess."
fi
# Save prior boot-state so a failed trial-state write can be fully undone.
_prior_state="$OTA_EFI/.boot-state.prev-ota"
rm -f "$_prior_state"
[ -f "$OTA_STATE" ] && cp "$OTA_STATE" "$_prior_state"
ota_marker_write prepare-activating
mv "$OTA_ACTIVE" "$_old_tmp" || { ota_marker_clear; ota_die "could not move current UniXNU aside; nothing was activated"; }
ota_sync
if ! mv "$OTA_NEXT/UniXNU" "$OTA_ACTIVE"; then
  ota_warn "activating EFI.next failed; trying to put the current version back"
  if mv "$_old_tmp" "$OTA_ACTIVE"; then
    ota_marker_clear
    ota_die "activation failed and was undone; esp still boots the current version. EFI.prev and EFI.next are intact."
  fi
  ota_die "activation failed AND restore failed. DO NOT REBOOT. Marker phase=prepare-activating kept. By hand: move $_old_tmp back to $OTA_ACTIVE (EFI.prev/UniXNU is also a full copy of the old version), then delete $OTA_MARKER."
fi
ota_sync
# Trial is live. Write boot-state FIRST: if it fails, roll the renames back
# so the trial is never live without a failure counter. Only then delete
# the old tree. Marker clears only after state write+readback succeeds.
if ! ( ota_state_write trial 0 2 xnu xnu-prev ); then
  ota_warn "boot-state write failed; rolling activation renames back"
  if mv "$OTA_ACTIVE" "$OTA_NEXT/UniXNU" && mv "$_old_tmp" "$OTA_ACTIVE"; then
    if [ -f "$_prior_state" ]; then mv "$_prior_state" "$OTA_STATE"; else rm -f "$OTA_STATE" "$OTA_COUNT"; fi
    ota_marker_clear
    ota_die "activation undone after boot-state failure; esp still boots the current version. EFI.prev/EFI.next intact."
  fi
  ota_die "boot-state write failed AND rename rollback failed. DO NOT REBOOT. Marker kept. By hand: move $OTA_ACTIVE to $OTA_NEXT/UniXNU, move $_old_tmp to $OTA_ACTIVE, restore $_prior_state to $OTA_STATE, delete $OTA_MARKER."
fi
ota_marker_clear
rm -f "$_prior_state"
rm -rf "$_old_tmp" || ota_warn "could not remove $_old_tmp (harmless duplicate of EFI.prev; delete it by hand later)"
ota_sync

echo
echo "OTA trial prepared."
echo "  New version : active at $OTA_ACTIVE (default entry: xnu)"
echo "  Old version : $OTA_PREV/UniXNU, also menu entry xnu-prev"
echo "  State       : state=trial attempts=0 max_failures=2 ($OTA_STATE)"
echo
echo "Next steps:"
echo "  1. Unmount esp cleanly / sync, then reboot and let the menu boot xnu."
echo "  2. If the new version reaches the desktop: reboot to HyperOS/TWRP,"
echo "     mount esp, run:  sh promote.sh $ESP_MOUNT"
echo "  3. If it fails twice, the selector defaults to xnu-prev by itself"
echo "     (needs the OTA guard build; otherwise pick xnu-prev in the menu)."
echo "     Then run rollback.sh to restore EFI.prev fully."
echo "  Do not leave the trial un-promoted: a third menu arrival counts as"
echo "  a failed trial even if the boots in between actually worked."
