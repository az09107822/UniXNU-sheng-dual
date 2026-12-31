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
ota_show_state

_cur_state=$(ota_state_get state)
case "$_cur_state" in
  trial|rolled-back)
    ;;
  stable)
    echo "Already promoted (state=stable). Nothing to do."
    [ "$DROP_PREV" -eq 1 ] || exit 0
    ;;
  '')
    ota_die "no $OTA_STATE found; there is no OTA trial to promote. (If you just booted the trial, check you mounted the right esp.)" ;;
  *)
    ota_die "unknown state '$_cur_state' in $OTA_STATE; refusing to guess. Inspect the file by hand." ;;
esac

if [ "$_cur_state" = "rolled-back" ]; then
  ota_warn "state=rolled-back: the selector already fell back to xnu-prev after failed trial boots."
  ota_warn "Promoting now would make the (apparently broken) trial version permanent."
  ota_confirm "Really promote anyway?"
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
echo "Promoted: state=stable."

if [ "$DROP_PREV" -eq 1 ]; then
  if [ -d "$OTA_PREV" ]; then
    ota_confirm "Delete $OTA_PREV (the old version) now?"
    rm -rf "$OTA_PREV" || ota_die "could not delete $OTA_PREV (promotion itself already succeeded)"
    echo "Deleted $OTA_PREV."
  fi
  # Remove the xnu-prev [[entry]] block (and its prepare-next comment)
  # from the active unixnu.toml; leave every other byte alone.
  _toml="$OTA_ACTIVE/unixnu.toml"
  if [ -n "$(ota_toml_entry_block "$_toml" xnu-prev)" ]; then
    awk '
      /^[[:space:]]*fallback[[:space:]]*=[[:space:]]*"xnu-prev"[[:space:]]*$/ { next }
      /^# Added by scripts\/esp-ota\/prepare-next\.sh/ {
        if (inentry && id != "xnu-prev") printf "%s", buf
        inentry=0; buf=""; skipcomment=1; next
      }
      skipcomment > 0 { skipcomment--; next }
      /^\[\[entry\]\][[:space:]]*$/ {
        if (inentry && id != "xnu-prev") printf "%s", buf
        inentry=1; buf=$0 ORS; id=""; next
      }
      /^\[/ {
        if (inentry && id != "xnu-prev") printf "%s", buf
        inentry=0; buf=""; print; next
      }
      {
        if (inentry) {
          buf = buf $0 ORS
          line = $0
          if (line ~ /^[[:space:]]*id[[:space:]]*=/) {
            sub(/^[[:space:]]*id[[:space:]]*=[[:space:]]*"/, "", line)
            sub(/".*$/, "", line)
            id = line
          }
        } else {
          print
        }
      }
      END { if (inentry && id != "xnu-prev") printf "%s", buf }
    ' "$_toml" > "$_toml.ota-tmp" || ota_die "could not rewrite $_toml (promotion itself already succeeded)"
    # Sanity: the xnu entry and the file structure must survive.
    if [ -z "$(ota_toml_entry_block "$_toml.ota-tmp" xnu)" ]; then
      rm -f "$_toml.ota-tmp"
      ota_die "rewritten unixnu.toml lost the xnu entry; kept the original. Remove xnu-prev by hand if wanted."
    fi
    mv "$_toml.ota-tmp" "$_toml" || ota_die "could not install rewritten $_toml"
    echo "Removed xnu-prev entry from unixnu.toml."
  fi
  ota_sync
fi

echo
echo "Done. The promoted version is now the permanent default (xnu)."
echo "Unmount esp cleanly / sync before rebooting."
