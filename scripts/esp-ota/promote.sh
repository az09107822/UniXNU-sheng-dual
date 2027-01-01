#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
#
# promote.sh -- the OTA trial worked; make the new version permanent.
#
# Run this after the trial version has booted to the desktop at least
# once. It flips EFI/boot-state from state=trial to state=stable and
# resets the attempt counter, so the selector stops counting and never
# auto-falls-back. The old version stays available as menu entry
# xnu-prev / EFI.prev until you drop it.
#
# Usage:
#   sh promote.sh [--yes] [--drop-prev] ESP_MOUNT
#
#   --drop-prev   also delete EFI.prev (the old version) and remove the
#                 xnu-prev entry from unixnu.toml. Frees esp space but
#                 removes the manual fallback; the next prepare-next.sh
#                 will make a fresh EFI.prev from the promoted version.
#
# Only copies/edits files inside ESP_MOUNT. Never flashes anything,
# never touches userdata. See README.md in this folder.

set -u

OTA_SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck disable=SC1091
. "$OTA_SCRIPT_DIR/lib.sh"

OTA_YES=0
DROP_PREV=0
while [ $# -gt 0 ]; do
  case "$1" in
    --yes) OTA_YES=1; shift ;;
    --drop-prev) DROP_PREV=1; shift ;;
    --) shift; break ;;
    -*) ota_die "unknown option: $1 (usage: promote.sh [--yes] [--drop-prev] ESP_MOUNT)" ;;
    *) break ;;
  esac
done
[ $# -eq 1 ] || ota_die "usage: promote.sh [--yes] [--drop-prev] ESP_MOUNT"

ota_check_esp "$1"
ota_acquire_lock
ota_show_state
_marker_phase=$(ota_marker_phase)
case "$_marker_phase" in
  ""|promote-drop) ;;
  *) ota_die "interrupted OTA activation marker present (phase=$_marker_phase). Run rollback.sh first; refusing to promote a half-activated trial." ;;
esac

_cur_state=$(ota_state_classify)
case "$_cur_state" in
  trial|rolled-back)
    ;;
  stable)
    echo "Already promoted (state=stable). Nothing to do."
    [ "$DROP_PREV" -eq 1 ] || exit 0
    ;;
  none)
    ota_die "no $OTA_STATE found; there is no OTA trial to promote. (If you just booted the trial, check you mounted the right esp.)" ;;
  *)
    ota_die "unrecognised boot-state in $OTA_STATE (state='$(ota_state_get state)'); refusing to guess. Inspect the file by hand." ;;
esac

if [ "$_cur_state" = "rolled-back" ]; then
  ota_warn "state=rolled-back: the selector already fell back to xnu-prev after failed trial boots."
  ota_warn "Promoting now would make the (apparently broken) trial version permanent."
  ota_confirm "Really promote anyway?"
fi

# --drop-prev removes the xnu-prev entry; refuse up front (before
# anything is changed or deleted) if the menu defaults to it.
if [ "$DROP_PREV" -eq 1 ] && \
   [ "$(ota_toml_boot_value "$OTA_ACTIVE/unixnu.toml" default)" = "xnu-prev" ]; then
  ota_die "[boot] default is xnu-prev in $OTA_ACTIVE/unixnu.toml; refusing --drop-prev (nothing was changed). Set default = \"xnu\" first, then re-run."
fi

echo
echo "Plan:"
echo "  $OTA_STATE -> state=stable, attempts=0 (selector stops counting)"
if [ "$DROP_PREV" -eq 1 ]; then
  echo "  delete $OTA_PREV and remove the xnu-prev menu entry (old version gone)"
else
  echo "  keep $OTA_PREV and the xnu-prev menu entry as a manual fallback"
fi
echo "  NOT touched: userdata, unixnu root/Data partitions, boot_a, GPT"
echo
ota_confirm "Promote the trial version to permanent?"

ota_state_write stable 0 2 xnu xnu-prev
[ "$DROP_PREV" -eq 1 ] && ota_marker_write promote-drop
echo "Promoted: state=stable."

if [ "$DROP_PREV" -eq 1 ]; then
  # Order matters: strip xnu-prev from toml FIRST (verified on a copy),
  # delete EFI.prev LAST. Deleting prev first and then failing the toml
  # rewrite would leave a menu entry pointing at a deleted directory.
  # Remove the xnu-prev [[entry]] block (and its prepare-next comment
  # and the [boot] fallback key pointing at it) from the active
  # unixnu.toml, via the shared lib.sh strip helper. Work on a copy
  # first so the original survives if the result fails sanity checks.
  _toml="$OTA_ACTIVE/unixnu.toml"
  if [ "$(ota_toml_boot_value "$_toml" default)" = "xnu-prev" ]; then
    ota_die "[boot] default is xnu-prev in $_toml; refusing to remove the entry the menu defaults to (promotion itself already succeeded). Set default = \"xnu\" first, then re-run with --drop-prev."
  fi
  _toml_copy="$_toml.ota-strip"
  cp "$_toml" "$_toml_copy" || ota_die "could not copy $_toml (promotion itself already succeeded)"
  if ! ota_toml_strip_entry "$_toml_copy" xnu-prev; then
    rm -f "$_toml_copy"
    ota_die "could not rewrite $_toml (promotion itself already succeeded)"
  fi
  # Sanity: xnu must survive, xnu-prev and its fallback key must be gone.
  if [ -z "$(ota_toml_entry_block "$_toml_copy" xnu)" ] || \
     [ -n "$(ota_toml_entry_block "$_toml_copy" xnu-prev)" ] || \
     [ "$(ota_toml_boot_value "$_toml_copy" fallback)" = "xnu-prev" ]; then
    rm -f "$_toml_copy"
    ota_die "rewritten unixnu.toml failed sanity checks; kept the original. Remove xnu-prev by hand if wanted."
  fi
  if cmp -s "$_toml" "$_toml_copy"; then
    rm -f "$_toml_copy"
    echo "No xnu-prev entry or fallback key in unixnu.toml; nothing to remove."
  else
    mv "$_toml_copy" "$_toml" || ota_die "could not install rewritten $_toml"
    echo "Removed xnu-prev entry (and its fallback key) from unixnu.toml."
  fi
  if [ -d "$OTA_PREV" ]; then
    ota_confirm "Delete $OTA_PREV (the old version) now?"
    rm -rf "$OTA_PREV" || ota_die "could not delete $OTA_PREV (promotion itself already succeeded)"
    echo "Deleted $OTA_PREV."
  fi
  ota_sync
fi
ota_marker_clear

echo
echo "Done. The promoted version is now the permanent default (xnu)."
echo "Unmount esp cleanly / sync before rebooting."
