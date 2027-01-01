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
  ( cd "$_ota_dir" && find . \( -type f -o -type l \) | LC_ALL=C sort ) | while IFS= read -r _ota_rel; do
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
  _ota_count=0
  [ -s "$_ota_man" ] || { echo "  EMPTY MANIFEST: $_ota_man" >&2; return 1; }
  while IFS= read -r _ota_line; do
    case "$_ota_line" in
      ''|'#'*) continue ;;
    esac
    _ota_want=$(printf '%s' "$_ota_line" | awk '{print $1}')
    _ota_rel=$(printf '%s' "$_ota_line" | sed 's/^[^ ]*  //')
    _ota_count=$((_ota_count + 1))
    case "$_ota_want" in
      *[!0-9a-fA-F]*|'') echo "  BAD SHA256 in manifest: $_ota_line" >&2; _ota_bad=1; continue ;;
    esac
    [ "${#_ota_want}" -eq 64 ] || { echo "  BAD SHA256 LENGTH: $_ota_line" >&2; _ota_bad=1; continue; }
    case "$_ota_rel" in
      ''|/*|../*|*/../*|*/..) echo "  BAD PATH in manifest: $_ota_rel" >&2; _ota_bad=1; continue ;;
    esac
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
  [ "$_ota_count" -gt 0 ] && [ "$_ota_bad" -eq 0 ]
}

# --- esp layout -------------------------------------------------------------
# After ota_check_esp ESP_DIR these are set:
#   OTA_ESP, OTA_EFI (=ESP/EFI), OTA_ACTIVE (=ESP/EFI/UniXNU),
#   OTA_PREV (=ESP/EFI.prev), OTA_NEXT (=ESP/EFI.next),
#   OTA_STATE (=ESP/EFI/boot-state), OTA_COUNT (=ESP/EFI/boot-count)
ota_check_esp() {
  OTA_ESP=$1
  [ -n "$OTA_ESP" ] || ota_die "missing esp mount directory argument"
  while [ "$OTA_ESP" != "/" ] && [ "${OTA_ESP%/}" != "$OTA_ESP" ]; do OTA_ESP=${OTA_ESP%/}; done
  [ "$OTA_ESP" != "/" ] || ota_die "refusing esp mount '/'"
  [ -d "$OTA_ESP" ] || ota_die "esp mount directory not found: $OTA_ESP"
  [ ! -L "$OTA_ESP" ] || ota_die "esp mount is a symlink: $OTA_ESP; pass the real mount point"
  OTA_EFI="$OTA_ESP/EFI"
  OTA_ACTIVE="$OTA_EFI/UniXNU"
  OTA_PREV="$OTA_ESP/EFI.prev"
  OTA_NEXT="$OTA_ESP/EFI.next"
  OTA_STATE="$OTA_EFI/boot-state"
  OTA_COUNT="$OTA_EFI/boot-count"
  OTA_MARKER="$OTA_EFI/.ota-activating"
  for _ota_p in "$OTA_EFI" "$OTA_ACTIVE" "$OTA_PREV" "$OTA_NEXT"; do
    [ ! -L "$_ota_p" ] || ota_die "$_ota_p is a symlink; refusing OTA through symlinked esp layout"
  done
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
  # 卷标校验：能查到卷标时必须正好 SHENGESP，防指向错误目录就 rm EFI.prev/next。
  # 查不到卷标（TWRP/Linux 无 diskutil/blkid 权限等）不拦，只警告。
  _ota_label=""
  if command -v diskutil >/dev/null 2>&1; then
    _ota_label=$(diskutil info "$OTA_ESP" 2>/dev/null | awk -F: '/Volume Name/ {gsub(/^ +| +$/,"",$2); print $2; exit}')
  fi
  if [ -z "$_ota_label" ] && command -v blkid >/dev/null 2>&1 && [ -r /proc/mounts ]; then
    _ota_src2=$(awk -v mp="$OTA_ESP" '$2 == mp {print $1; exit}' /proc/mounts)
    [ -n "$_ota_src2" ] && _ota_label=$(blkid -o value -s LABEL "$_ota_src2" 2>/dev/null || echo "")
  fi
  case "$_ota_label" in
    "") ota_warn "could not verify esp volume label (expected SHENGESP); continuing on path checks only" ;;
    SHENGESP) ;;
    *) ota_die "esp volume label is '$_ota_label', not SHENGESP. Refusing: $OTA_ESP is probably not the esp partition." ;;
  esac
}

# --- boot-state / boot-count markers ----------------------------------------
# Canonical format (the only format ota_state_write ever writes, and the
# format ShengOtaBootGuard() in scripts/patch-uefi-multiboot.py rewrites
# in place at the same byte length):
#
#   EFI/boot-state   ASCII, LF only, no BOM, keys in this exact order,
#                    no spaces around '=', one trailing newline:
#     state=trial        (trial | stable | rolled-back, padded to 12)
#     attempts=0         (single digit 0-9, unconfirmed trial boots)
#     max_failures=2     (single digit 1-9, trial boots before fallback)
#     default_id=xnu     (entry id booted during the trial)
#     fallback_id=xnu-prev
#   EFI/boot-count   mirror of attempts only: one digit + LF (2 bytes).
#
# boot-state is authoritative; boot-count is only a human-readable
# mirror. Readers (ota_state_get / ota_count_get / ota_state_classify,
# shared by prepare-next.sh, promote.sh and rollback.sh, and mirrored
# by the switch-to-android app) are tolerant about how a marker was
# produced -- BOM, CRLF/CR, leading/trailing whitespace, whitespace
# around '=', and padding after the value are all normalised away --
# but strict about meaning: duplicate keys with conflicting values,
# unknown states and non-digit counters are reported as unknown rather
# than guessed at. Writers are strict: only the canonical format above
# is ever written, via temp-file + rename in the same directory.
#
# Keep this format in sync with ShengOtaBootGuard() in
# scripts/patch-uefi-multiboot.py and readOTAState() in
# tools/switch-to-android/SwitchToAndroid.swift.

# ota_marker_trim VALUE -> VALUE without CR or surrounding whitespace.
# (BOM only ever appears at the start of a marker *file*; ota_state_get
# strips it there. A BOM in a value passed here fails validation.)
ota_marker_trim() {
  printf '%s' "$1" | tr -d '\r' | sed \
    -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

# ota_state_get KEY -> normalised value, empty if file/key missing.
# The value is the first whitespace-separated token after '=', so the
# fixed-width padding (and any trailing comment) is dropped. If the
# key appears more than once with conflicting values, prints
# __duplicate__ so callers refuse to guess instead of picking one.
ota_state_get() {
  [ -f "$OTA_STATE" ] || return 0
  awk -v want="$1" '
    {
      line = $0
      sub(/\r$/, "", line)
      if (NR == 1) sub(/^\357\273\277/, "", line)
      sub(/^[[:space:]]+/, "", line)
      eq = index(line, "=")
      if (eq == 0) next
      key = substr(line, 1, eq - 1)
      sub(/[[:space:]]+$/, "", key)
      if (key != want) next
      val = substr(line, eq + 1)
      sub(/^[[:space:]]+/, "", val)
      sub(/[[:space:]].*$/, "", val)
      if (!seen) { seen = 1; first = val }
      else if (val != first) conflict = 1
    }
    END {
      if (conflict) print "__duplicate__"
      else if (seen) print first
    }
  ' "$OTA_STATE"
}

# ota_count_get -> normalised boot-count digit, empty if the mirror is
# missing or does not contain exactly one digit.
ota_count_get() {
  [ -f "$OTA_COUNT" ] || return 0
  _ota_count=$(ota_marker_trim "$(cat "$OTA_COUNT")")
  case "$_ota_count" in
    [0-9]) printf '%s\n' "$_ota_count" ;;
    *) : ;;
  esac
}

# ota_state_classify -> trial | stable | rolled-back | none | unknown
# The one shared interpretation of boot-state for all three scripts:
#   none     no boot-state file (no OTA ever prepared / already cleaned)
#   unknown  file exists but state is missing, unrecognised or
#            duplicated with conflicting values -- never guess
ota_state_classify() {
  [ -f "$OTA_STATE" ] || { echo none; return 0; }
  _ota_class=$(ota_state_get state)
  case "$_ota_class" in
    trial|stable|rolled-back) printf '%s\n' "$_ota_class" ;;
    *) echo unknown ;;
  esac
}

# ota_state_write STATE ATTEMPTS MAX_FAILURES DEFAULT_ID FALLBACK_ID
# Validates every field, then writes the canonical format (see above)
# to boot-state and the attempts mirror to boot-count, each via
# temp-file + rename, and reads boot-state back to verify.
ota_state_write() {
  _ota_state=$(ota_marker_trim "$1")
  _ota_attempts=$(ota_marker_trim "$2")
  _ota_max=$(ota_marker_trim "$3")
  _ota_default=$(ota_marker_trim "$4")
  _ota_fallback=$(ota_marker_trim "$5")
  case "$_ota_state" in
    trial|stable|rolled-back) ;;
    *) ota_die "state must be trial, stable or rolled-back, got '$_ota_state'" ;;
  esac
  case "$_ota_attempts" in [0-9]) ;; *) ota_die "attempts must be a single digit, got '$_ota_attempts'" ;; esac
  case "$_ota_max" in [1-9]) ;; *) ota_die "max_failures must be a single digit 1-9, got '$_ota_max'" ;; esac
  # Entry ids: token characters only, at most 31 chars (the selector
  # guard copies them into 32-byte buffers), and default != fallback.
  for _ota_id in "$_ota_default" "$_ota_fallback"; do
    case "$_ota_id" in
      ''|*[!A-Za-z0-9_.-]*)
        ota_die "entry id must match [A-Za-z0-9_.-]+, got '$_ota_id'" ;;
    esac
    [ "${#_ota_id}" -le 31 ] || ota_die "entry id longer than 31 chars: '$_ota_id'"
  done
  [ "$_ota_default" != "$_ota_fallback" ] || \
    ota_die "default_id and fallback_id must differ (both '$_ota_default')"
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
  # boot-count mirror, same temp+rename discipline. It is not
  # authoritative, so a failure here only warns.
  _ota_tmp="$OTA_EFI/.boot-count.tmp"
  if printf '%s\n' "$_ota_attempts" > "$_ota_tmp" && \
     mv -f "$_ota_tmp" "$OTA_COUNT"; then
    :
  else
    rm -f "$_ota_tmp"
    ota_warn "could not write $OTA_COUNT mirror (boot-state itself is fine)"
  fi
  # Read back through the normalising reader: what is on disk must mean
  # exactly what we intended to write.
  if [ "$(ota_state_get state)" != "$_ota_state" ] || \
     [ "$(ota_state_get attempts)" != "$_ota_attempts" ] || \
     [ "$(ota_state_get max_failures)" != "$_ota_max" ] || \
     [ "$(ota_state_get default_id)" != "$_ota_default" ] || \
     [ "$(ota_state_get fallback_id)" != "$_ota_fallback" ]; then
    ota_die "boot-state read-back mismatch in $OTA_STATE; inspect it by hand before rebooting"
  fi
  ota_sync
}

ota_show_state() {
  if [ -f "$OTA_STATE" ]; then
    echo "Current $OTA_STATE (classified: $(ota_state_classify)):"
    # Display without CR so a CRLF marker cannot garble the terminal.
    sed -e 's/\r$//' -e 's/^/  /' "$OTA_STATE"
    if [ -f "$OTA_COUNT" ]; then
      echo "  boot-count mirror: $(ota_count_get)"
    fi
  else
    echo "No $OTA_STATE yet (no OTA trial in progress)."
  fi
}

# --- toml helpers -------------------------------------------------------------
# Entry blocks are [[entry]] tables with an id = "..." (or '...') line.
# These helpers are deliberately simple line scanners, not a TOML parser;
# anything they cannot recognise is treated strictly (see the duplicate
# key check) rather than guessed at.

# ota_toml_entry_block TOML ID
# Prints every [[entry]] block whose id = "ID" (up to the next [section]).
ota_toml_entry_block() {
  awk -v want="$2" '
    /^[[:space:]]*\[\[[[:space:]]*entry[[:space:]]*\]\]/ {
      if (inentry && id == want) printf "%s", buf
      inentry=1; buf=$0 ORS; id=""; next
    }
    /^[[:space:]]*\[/ { if (inentry && id == want) printf "%s", buf; inentry=0; buf=""; next }
    {
      if (inentry) {
        buf = buf $0 ORS
        line = $0
        if (line ~ /^[[:space:]]*id[[:space:]]*=/) {
          sub(/^[[:space:]]*id[[:space:]]*=[[:space:]]*["\47]/, "", line)
          sub(/["\47].*$/, "", line)
          id = line
        }
      }
    }
    END { if (inentry && id == want) printf "%s", buf }
  ' "$1"
}

# ota_toml_count_entry_id TOML ID -> number of [[entry]] blocks with that id.
ota_toml_count_entry_id() {
  _ota_block=$(ota_toml_entry_block "$1" "$2")
  if [ -z "$_ota_block" ]; then
    echo 0
  else
    printf '%s\n' "$_ota_block" | grep -c '^[[:space:]]*\[\['
  fi
}

# ota_toml_boot_value TOML KEY -> value of KEY in [boot] (or at the top
# level, where some loaders also look), normalised: BOM/CRLF and
# surrounding whitespace/quotes removed. Empty if absent. If the key is
# duplicated with conflicting values, prints __duplicate__.
ota_toml_boot_value() {
  awk -v want="$2" '
    {
      line = $0
      sub(/\r$/, "", line)
      if (NR == 1) sub(/^\357\273\277/, "", line)
      trimmed = line
      sub(/^[[:space:]]+/, "", trimmed)
      if (trimmed ~ /^\[\[?[[:space:]]*[A-Za-z0-9_.-]+[[:space:]]*\]\]?[[:space:]]*(#.*)?$/) {
        section = trimmed
        sub(/^\[\[?[[:space:]]*/, "", section)
        sub(/[[:space:]]*\]\]?.*$/, "", section)
        next
      }
      if (section != "" && section != "boot") next
      if (trimmed !~ /^[A-Za-z0-9_.-]+[[:space:]]*=/) next
      key = trimmed
      sub(/[[:space:]]*=.*$/, "", key)
      if (key != want) next
      val = trimmed
      sub(/^[^=]*=[[:space:]]*/, "", val)
      if (val ~ /^["\47]/) {
        sub(/^["\47]/, "", val)
        sub(/["\47].*$/, "", val)
      } else {
        sub(/[[:space:]#].*$/, "", val)
      }
      if (!seen) { seen = 1; first = val }
      else if (val != first) conflict = 1
    }
    END {
      if (conflict) print "__duplicate__"
      else if (seen) print first
    }
  ' "$1"
}

# ota_toml_strip_entry TOML ID
# Removes every [[entry]] block with the given id (and the prepare-next
# comment that precedes an injected xnu-prev), plus any [boot]/top-level
# fallback = "ID" key that would dangle once the entry is gone, in place
# via temp+rename. This is the one shared implementation: prepare-next
# uses it to clear a stale xnu-prev before injecting a fresh one, and
# promote --drop-prev uses it to remove xnu-prev for good. A
# default = "ID" key is deliberately NOT removed here (silently losing
# the menu default is worse than a dangling one); callers that care
# check ota_toml_boot_value first. Returns non-zero on failure; the
# file is then left unchanged.
ota_toml_strip_entry() {
  _ota_tmp="$1.ota-tmp"
  awk -v want="$2" '
    /^# Added by scripts\/esp-ota\/prepare-next\.sh/ {
      if (inentry && id != want) printf "%s", buf
      inentry=0; buf=""; skipcomment=1; next
    }
    skipcomment > 0 { skipcomment--; next }
    /^[[:space:]]*\[\[[[:space:]]*entry[[:space:]]*\]\]/ {
      if (inentry && id != want) printf "%s", buf
      inentry=1; section="entry"; buf=$0 ORS; id=""; next
    }
    /^[[:space:]]*\[/ {
      if (inentry && id != want) printf "%s", buf
      inentry=0; buf=""
      hdr = $0
      sub(/^[[:space:]]*\[\[?[[:space:]]*/, "", hdr)
      sub(/[[:space:]]*\]\]?.*$/, "", hdr)
      section = hdr
      print; next
    }
    {
      if (inentry) {
        buf = buf $0 ORS
        line = $0
        if (line ~ /^[[:space:]]*id[[:space:]]*=/) {
          sub(/^[[:space:]]*id[[:space:]]*=[[:space:]]*["\47]/, "", line)
          sub(/["\47].*$/, "", line)
          id = line
        }
      } else if ((section == "" || section == "boot") &&
                 $0 ~ /^[[:space:]]*fallback[[:space:]]*=/) {
        line = $0
        sub(/^[[:space:]]*fallback[[:space:]]*=[[:space:]]*["\47]/, "", line)
        sub(/["\47].*$/, "", line)
        if (line != want) print
        # else: dangling fallback to the stripped entry; drop the line
      } else {
        print
      }
    }
    END { if (inentry && id != want) printf "%s", buf }
  ' "$1" > "$_ota_tmp" || { rm -f "$_ota_tmp"; return 1; }
  mv "$_ota_tmp" "$1"
}

# ota_toml_set_boot_keys TOML
# Makes [boot] contain exactly one each of default/fallback/max_failures
# with the trial values: every existing copy of those keys in [boot] (or
# at the top level, where some loaders also look) is deleted first, then
# fresh keys are inserted once. A missing [boot] section is appended.
# Duplicate [boot] sections are refused. Returns non-zero on failure.
ota_toml_set_boot_keys() {
  _ota_boot_count=$(grep -c '^[[:space:]]*\[[[:space:]]*boot[[:space:]]*\]' "$1")
  if [ "$_ota_boot_count" -gt 1 ]; then
    echo "  duplicate [boot] sections in $1" >&2
    return 1
  fi
  _ota_tmp="$1.ota-tmp"
  awk '
    function bootkeys() {
      print "default = \"xnu\""
      print "fallback = \"xnu-prev\""
      print "max_failures = 2"
      print "timeout = 20"
    }
    /^[[:space:]]*\[[[:space:]]*boot[[:space:]]*\]/ {
      section="boot"; seenboot=1; print; bootkeys(); next
    }
    /^[[:space:]]*\[/ { section="other"; print; next }
    (section == "boot" || section == "") &&
      /^[[:space:]]*(default|fallback|max_failures|timeout)[[:space:]]*=/ { next }
    { print }
    END {
      if (!seenboot) {
        print ""
        print "[boot]"
        bootkeys()
      }
    }
  ' "$1" > "$_ota_tmp" || { rm -f "$_ota_tmp"; return 1; }
  mv "$_ota_tmp" "$1"
}

# ota_toml_check_no_duplicate_keys TOML
# Refuses duplicate keys within one table and duplicate [table] headers
# (both are invalid TOML and make the loader guess). Each [[array]]
# instance is its own table. Returns non-zero (and prints the offender)
# on any duplicate.
ota_toml_check_no_duplicate_keys() {
  awk -v file="$1" '
    /^[[:space:]]*\[\[/ {
      inst++; section="array" inst; next
    }
    /^[[:space:]]*\[/ {
      hdr=$0
      gsub(/[[:space:]]/, "", hdr)
      sub(/#.*$/, "", hdr)
      if (hdr in tables) {
        printf "  DUPLICATE TABLE %s in %s (line %d)\n", hdr, file, NR > "/dev/stderr"
        bad=1
      }
      tables[hdr]=1
      section=hdr
      next
    }
    /^[[:space:]]*[A-Za-z0-9_.-]+[[:space:]]*=/ {
      key=$0
      sub(/^[[:space:]]*/, "", key)
      sub(/[[:space:]]*=.*$/, "", key)
      id=section SUBSEP key
      if (id in seen) {
        printf "  DUPLICATE KEY %s in table %s of %s (line %d)\n", key, section, file, NR > "/dev/stderr"
        bad=1
      }
      seen[id]=1
    }
    END { exit (bad ? 1 : 0) }
  ' "$1"
}

# --- data-reset scan ----------------------------------------------------------
# An OTA must never erase the macOS Data store. The scan is strict and
# package-wide (S15): every entry in the bundle toml, every text file in
# the bundle, and every file/directory name is checked for data-reset
# style markers. The only allowed form is an explicit data-reset=0.
# A comment or doc merely mentioning data-reset therefore also refuses
# the bundle; remove the mention or set data-reset=0 explicitly.

# ota_scan_data_reset_stream LABEL -- reads stdin, prints offenders,
# returns non-zero if any marker is found.
ota_scan_data_reset_stream() {
  awk -v label="$1" '
    function bad(tok) {
      printf "  DATA-RESET MARKER: %s:%d: %s\n", label, NR, tok > "/dev/stderr"
      found=1
    }
    BEGIN {
      n=split("erase-data|erase_data|erase data|wipe-data|wipe_data|wipe data|format-data|format_data|format data|factory-reset|factory_reset|factory reset|datareset|初始化数据|数据初始化|清除数据|抹掉数据|恢复出厂", pats, "\\|")
    }
    {
      line=tolower($0)
      for (k=1; k<=n; k++) {
        if (index(line, pats[k]) > 0) bad(pats[k])
      }
      gsub(/data[_ ]reset/, "data-reset", line)
      rest=line
      while ((i=index(rest, "data-reset")) > 0) {
        tail=substr(rest, i+10)
        if (tail !~ /^[[:space:]]*=[[:space:]]*0([^0-9]|$)/) {
          bad("data-reset" substr(tail, 1, 12))
        }
        rest=substr(rest, i+10)
      }
    }
    END { exit (found ? 1 : 0) }
  '
}

# ota_scan_data_reset_file FILE -- dies if the file carries a marker.
ota_scan_data_reset_file() {
  if ! ota_scan_data_reset_stream "$1" < "$1"; then
    ota_die "$1 contains a data-reset / erase-data marker, which can erase macOS Data. Refusing OTA with this bundle."
  fi
}

# ota_scan_data_reset_bundle DIR
# Scans file/directory names (all files) and text-file contents under DIR.
# Binary payloads (kernel.macho etc.) are name-checked only: their bytes
# legitimately contain boot-argument strings.
ota_scan_data_reset_bundle() {
  _ota_bundle=$1
  ( cd "$_ota_bundle" && find . -print ) | while IFS= read -r _ota_rel; do
    _ota_base=${_ota_rel##*/}
    _ota_lower=$(printf '%s' "$_ota_base" | tr 'A-Z' 'a-z')
    case "$_ota_lower" in
      *data*reset*|*erase*data*|*wipe*data*|*format*data*|*factory*reset*|\
      *初始化*|*清除数据*|*抹掉数据*|*恢复出厂*)
        echo "  DATA-RESET MARKER in file name: $_ota_bundle/$_ota_rel" >&2
        exit 1
        ;;
    esac
  done || ota_die "bundle $_ota_bundle contains a data-reset / erase-data file name. Refusing OTA with this bundle."

  ( cd "$_ota_bundle" && find . -type f -print ) | while IFS= read -r _ota_rel; do
    _ota_lower=$(printf '%s' "$_ota_rel" | tr 'A-Z' 'a-z')
    case "$_ota_lower" in
      *.toml|*.txt|*.md|*.sh|*.plist|*.json|*.cfg|*.conf|*.ini|*.xml|\
      *.args|*.cmdline|*.bak|*.toml.*)
        ota_scan_data_reset_file "$_ota_bundle/$_ota_rel" || exit 1
        ;;
      *.*)
        : # binary payload: name already checked above
        ;;
      *)
        # Extensionless: scan only small files (scripts / arg lists),
        # not extensionless binaries.
        _ota_size=$(wc -c < "$_ota_bundle/$_ota_rel" 2>/dev/null | tr -d ' ')
        case "$_ota_size" in
          ''|*[!0-9]*) ;;
          *) [ "$_ota_size" -le 1048576 ] && { ota_scan_data_reset_file "$_ota_bundle/$_ota_rel" || exit 1; } ;;
        esac
        ;;
    esac
  done || ota_die "bundle $_ota_bundle failed the data-reset scan (see above). Refusing OTA with this bundle."
}

# ota_toml_check_no_data_reset TOML ID
# Refuses an entry carrying a data-reset marker anywhere in its block
# (args in any quoting, embedded in a longer token, ...), other than an
# explicit data-reset=0.
ota_toml_check_no_data_reset() {
  _ota_block=$(ota_toml_entry_block "$1" "$2")
  [ -n "$_ota_block" ] || ota_die "entry id=\"$2\" not found in $1"
  if ! printf '%s\n' "$_ota_block" | ota_scan_data_reset_stream "$1 entry $2"; then
    ota_die "entry id=\"$2\" in $1 contains a data-reset marker, which can erase macOS Data. Refusing OTA with this bundle."
  fi
}

# ota_dir_size_kb DIR -> total KiB (du -sk, portable enough).
ota_dir_size_kb() {
  du -sk "$1" 2>/dev/null | awk '{print $1}'
}

# ota_free_kb DIR -> free KiB on the filesystem holding DIR (df -k).
ota_free_kb() {
  df -k "$1" 2>/dev/null | awk 'NR==2 {print $4}'
}

# --- concurrency lock + activation marker -----------------------------------
# Two OTA scripts at once (or one script twice) can interleave renames and
# leave esp with no active EFI. mkdir is atomic on FAT32/POSIX: first wins.
# A crash leaves the lock behind on purpose (fail closed); remove it by hand
# only after confirming no OTA script is running.
ota_acquire_lock() {
  OTA_LOCK="$OTA_ESP/.ota-lock"
  if ! mkdir "$OTA_LOCK" 2>/dev/null; then
    ota_die "another esp-ota script holds $OTA_LOCK (or a crashed run left it). Confirm none is running, inspect EFI/.ota-activating, then remove the lock dir by hand."
  fi
  printf 'pid=%s\n' "$$" > "$OTA_LOCK/owner" 2>/dev/null || true
  trap 'ota_release_lock' EXIT INT TERM
  ota_sync
}
ota_release_lock() {
  if [ -n "${OTA_LOCK:-}" ] && [ -d "$OTA_LOCK" ]; then
    _ota_owner=$(cat "$OTA_LOCK/owner" 2>/dev/null || echo "")
    case "$_ota_owner" in
      "pid=$$") rm -rf "$OTA_LOCK" ;;
    esac
  fi
}
# Activation marker: written+synced BEFORE any rename swap, cleared only
# after boot-state is written+verified. If power dies in the rename window,
# the marker tells the next run exactly which phase was interrupted instead
# of guessing from directory names alone.
ota_marker_write() {
  printf 'phase=%s\n' "$1" > "$OTA_MARKER" || ota_die "cannot write $OTA_MARKER"
  ota_sync
}
ota_marker_phase() {
  [ -f "$OTA_MARKER" ] || return 0
  sed -n 's/^phase=//p' "$OTA_MARKER" | head -n 1 | tr -d '\r'
}
ota_marker_clear() {
  rm -f "$OTA_MARKER"
  ota_sync
}
