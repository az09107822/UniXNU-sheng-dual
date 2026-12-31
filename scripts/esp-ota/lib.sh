#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
#
# Shared helpers for the esp dual-slot OTA scripts (prepare-next.sh,
# promote.sh, rollback.sh). Source this file; do not run it directly.
# Keep the whole scripts/esp-ota/ folder together when copying to a
# computer / TWRP / Android shell.
#
# Design credit (ideas only, no code copied verbatim):
#   - "stage into next slot, verify, then promote" flow: OPPO Pad Mini
#     (OPD2515) scripts/prepare_esp_upgrade.py + OPDUpdater,
#     BSD-2-Clause-Patent, OPPO Pad Mini (OPD2515) Native macOS Port
#     contributors.
#   - "two unconfirmed boots -> automatic fallback" BootGuard idea:
#     Snapdragon8Elite-Hackintosh (sd8e), MIT License, mccding and the
#     Snapdragon8Elite-Hackintosh contributors.
#
# Safety rules baked into every script using this library:
#   - Only ever touches files under the esp mount directory given on the
#     command line. Never runs fastboot / dd / mkfs, never flashes any
#     partition, and in particular never touches Android `userdata`.
#   - Refuses to run if the esp mount looks like it is backed by a
#     partition named userdata (best-effort check via /proc/mounts).
#   - Every destructive step is preceded by a printed plan and an
#     explicit confirmation (type YES), unless --yes was passed.
#   - On failure the scripts stop and print exactly what state the esp
#     is in and how to recover by hand. They never retry destructive
#     steps automatically.

ota_die() {
  echo "ERROR: $*" >&2
  exit 1
}

ota_warn() {
  echo "WARNING: $*" >&2
}

ota_info() {
  echo "==> $*"
}

# ota_confirm "question" -- honours OTA_YES=1 (--yes).
ota_confirm() {
  if [ "${OTA_YES:-0}" = "1" ]; then
    echo "==> $1 (--yes given, continuing)"
    return 0
  fi
  printf '%s\nType YES to continue, anything else to stop: ' "$1"
  read -r _ota_answer || _ota_answer=""
  if [ "$_ota_answer" != "YES" ]; then
    echo "Stopped by user. Nothing further was changed by this step."
    exit 1
  fi
}

ota_sync() {
  # FAT32 on the tablet must be flushed before unmount/reboot.
  sync 2>/dev/null || true
}

# --- sha256 ---------------------------------------------------------------
# Pick a sha256 tool once: sha256sum (Linux/TWRP/Android), shasum (macOS),
# or openssl as a last resort.
OTA_SHA256=""
if command -v sha256sum >/dev/null 2>&1; then
  OTA_SHA256="sha256sum"
elif command -v shasum >/dev/null 2>&1; then
  OTA_SHA256="shasum"
elif command -v openssl >/dev/null 2>&1; then
  OTA_SHA256="openssl"
fi

ota_sha256_file() {
  # $1 = file; prints hex digest only.
  case "$OTA_SHA256" in
    sha256sum) sha256sum "$1" | awk '{print $1}' ;;
    shasum)    shasum -a 256 "$1" | awk '{print $1}' ;;
    openssl)   openssl dgst -sha256 "$1" | awk '{print $NF}' ;;
    *)         ota_die "no sha256 tool found (need sha256sum, shasum, or openssl)" ;;
  esac
}

# ota_manifest DIR OUTFILE
# Writes "<sha256>  <relative/path>" lines for every regular file under DIR,
# sorted by path. File names containing newlines are not supported (the esp
# bundle never has any); spaces are fine.
ota_manifest() {
  _ota_dir=$1
  _ota_out=$2
  : > "$_ota_out" || ota_die "cannot write manifest $_ota_out"
  ( cd "$_ota_dir" && find . -type f | LC_ALL=C sort ) | while IFS= read -r _ota_rel; do
    _ota_rel=${_ota_rel#./}
    _ota_sum=$(ota_sha256_file "$_ota_dir/$_ota_rel") || exit 1
    printf '%s  %s\n' "$_ota_sum" "$_ota_rel" >> "$_ota_out" || exit 1
  done
  [ -s "$_ota_out" ] || ota_die "manifest for $_ota_dir is empty; refusing to continue"
}

# ota_verify_manifest DIR MANIFEST
# Recomputes every digest in MANIFEST against DIR. Returns non-zero and
# prints the offending file on any mismatch / missing file.
ota_verify_manifest() {
  _ota_dir=$1
  _ota_man=$2
  _ota_bad=0
  while IFS= read -r _ota_line; do
    case "$_ota_line" in
      ''|'#'*) continue ;;
    esac
    _ota_want=$(printf '%s' "$_ota_line" | awk '{print $1}')
    _ota_rel=$(printf '%s' "$_ota_line" | sed 's/^[^ ]*  //')
    if [ ! -f "$_ota_dir/$_ota_rel" ]; then
      echo "  MISSING: $_ota_rel" >&2
      _ota_bad=1
      continue
    fi
    _ota_got=$(ota_sha256_file "$_ota_dir/$_ota_rel")
    if [ "$_ota_got" != "$_ota_want" ]; then
      echo "  SHA256 MISMATCH: $_ota_rel" >&2
      echo "    expected $_ota_want" >&2
      echo "    got      $_ota_got" >&2
      _ota_bad=1
    fi
  done < "$_ota_man"
  [ "$_ota_bad" -eq 0 ]
}

# --- esp layout -------------------------------------------------------------
# After ota_check_esp ESP_DIR these are set:
#   OTA_ESP, OTA_EFI (=ESP/EFI), OTA_ACTIVE (=ESP/EFI/UniXNU),
#   OTA_PREV (=ESP/EFI.prev), OTA_NEXT (=ESP/EFI.next),
#   OTA_STATE (=ESP/EFI/boot-state), OTA_COUNT (=ESP/EFI/boot-count)
ota_check_esp() {
  OTA_ESP=$1
  [ -n "$OTA_ESP" ] || ota_die "missing esp mount directory argument"
  [ -d "$OTA_ESP" ] || ota_die "esp mount directory not found: $OTA_ESP"
  OTA_EFI="$OTA_ESP/EFI"
  OTA_ACTIVE="$OTA_EFI/UniXNU"
  OTA_PREV="$OTA_ESP/EFI.prev"
  OTA_NEXT="$OTA_ESP/EFI.next"
  OTA_STATE="$OTA_EFI/boot-state"
  OTA_COUNT="$OTA_EFI/boot-count"
  [ -f "$OTA_ACTIVE/unixnu.toml" ] || \
    ota_die "$OTA_ACTIVE/unixnu.toml not found. Is $OTA_ESP really the mounted esp partition (FAT32, containing EFI/UniXNU)?"

  # Best-effort guard: never operate on a mount backed by `userdata`.
  # These scripts only copy files inside the given directory and never
  # flash anything, but pointing them at userdata would still be wrong.
  if [ -r /proc/mounts ]; then
    _ota_src=$(awk -v mp="$OTA_ESP" '$2 == mp {print $1; exit}' /proc/mounts)
    case "$_ota_src" in
      *userdata*)
        ota_die "$OTA_ESP is backed by $_ota_src (userdata). Refusing: esp OTA must only touch the esp partition." ;;
    esac
  fi
  case "$OTA_ESP" in
    *userdata*)
      ota_die "esp path '$OTA_ESP' contains 'userdata'. Refusing." ;;
  esac
}

# --- boot-state -------------------------------------------------------------
# Fixed-format ASCII file at EFI/boot-state, also mirrored (attempts only)
# to EFI/boot-count. The UEFI selector patch rewrites boot-state in place
# with the same byte length, so every field is padded to a fixed width:
#
#   state=trial        (trial | stable | rolled-back, padded to 12 chars)
#   attempts=0         (single digit 0-9, unconfirmed trial boots so far)
#   max_failures=2     (single digit; trial boots allowed before fallback)
#   default_id=xnu     (entry id booted during the trial)
#   fallback_id=xnu-prev
#
# Keep this format in sync with ShengOtaBootGuard() in
# scripts/patch-uefi-multiboot.py.

# ota_state_get KEY -> value (trimmed), empty if file/key missing.
ota_state_get() {
  [ -f "$OTA_STATE" ] || return 0
  sed -n "s/^$1=//p" "$OTA_STATE" | head -n 1 | sed 's/[[:space:]]*$//'
}

# ota_state_write STATE ATTEMPTS MAX_FAILURES DEFAULT_ID FALLBACK_ID
ota_state_write() {
  _ota_state=$1
  _ota_attempts=$2
  _ota_max=$3
  _ota_default=$4
  _ota_fallback=$5
  case "$_ota_attempts" in [0-9]) ;; *) ota_die "attempts must be a single digit, got '$_ota_attempts'" ;; esac
  case "$_ota_max" in [1-9]) ;; *) ota_die "max_failures must be a single digit 1-9, got '$_ota_max'" ;; esac
  # Write to a temp file in the same directory, then rename over the old
  # one, so a crash mid-write cannot leave a half-written state file.
  _ota_tmp="$OTA_EFI/.boot-state.tmp"
  {
    printf 'state=%-12s\n' "$_ota_state"
    printf 'attempts=%s\n' "$_ota_attempts"
    printf 'max_failures=%s\n' "$_ota_max"
    printf 'default_id=%s\n' "$_ota_default"
    printf 'fallback_id=%s\n' "$_ota_fallback"
  } > "$_ota_tmp" || ota_die "cannot write $_ota_tmp"
  mv -f "$_ota_tmp" "$OTA_STATE" || ota_die "cannot install $OTA_STATE"
  printf '%s\n' "$_ota_attempts" > "$OTA_COUNT" || ota_warn "could not write $OTA_COUNT mirror"
  ota_sync
}

ota_show_state() {
  if [ -f "$OTA_STATE" ]; then
    echo "Current $OTA_STATE:"
    sed 's/^/  /' "$OTA_STATE"
  else
    echo "No $OTA_STATE yet (no OTA trial in progress)."
  fi
}

# --- toml helpers -------------------------------------------------------------
# ota_toml_entry_block TOML ID
# Prints the [[entry]] block whose id = "ID" (up to the next [section]).
ota_toml_entry_block() {
  awk -v want="$2" '
    /^\[\[entry\]\][[:space:]]*$/ {
      if (inentry && id == want) printf "%s", buf
      inentry=1; buf=$0 ORS; id=""; next
    }
    /^\[/ { if (inentry && id == want) printf "%s", buf; inentry=0; buf=""; next }
    {
      if (inentry) {
        buf = buf $0 ORS
        line = $0
        if (line ~ /^[[:space:]]*id[[:space:]]*=/) {
          sub(/^[[:space:]]*id[[:space:]]*=[[:space:]]*"/, "", line)
          sub(/".*$/, "", line)
          id = line
        }
      }
    }
    END { if (inentry && id == want) printf "%s", buf }
  ' "$1"
}

# ota_toml_check_no_data_reset TOML ID
# Refuses an entry whose args contain data-reset other than data-reset=0:
# an OTA must never erase the macOS Data store. (Guard adapted from the
# OPD prepare_esp_upgrade.py first-install check.)
ota_toml_check_no_data_reset() {
  _ota_block=$(ota_toml_entry_block "$1" "$2")
  [ -n "$_ota_block" ] || ota_die "entry id=\"$2\" not found in $1"
  _ota_args=$(printf '%s\n' "$_ota_block" | sed -n 's/^[[:space:]]*args[[:space:]]*=[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' | head -n 1)
  for _ota_tok in $_ota_args; do
    case "$_ota_tok" in
      data-reset=0) ;;
      data-reset|data-reset=*)
        ota_die "entry id=\"$2\" in $1 contains '$_ota_tok', which can erase macOS Data. Refusing OTA with this bundle." ;;
    esac
  done
}

# ota_dir_size_kb DIR -> total KiB (du -sk, portable enough).
ota_dir_size_kb() {
  du -sk "$1" 2>/dev/null | awk '{print $1}'
}

# ota_free_kb DIR -> free KiB on the filesystem holding DIR (df -k).
ota_free_kb() {
  df -k "$1" 2>/dev/null | awk 'NR==2 {print $4}'
}
