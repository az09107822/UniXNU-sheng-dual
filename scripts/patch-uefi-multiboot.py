#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Idempotent multiboot patcher for UniXNU, uefi-sheng, and ShengUfs on sheng.

Applies the open-source multiboot components so UEFI reads /EFI/UniXNU/unixnu.toml
from a FAT32 ESP partition on UFS and can reboot directly into HyperOS (via SPMI
SDAM 0x7149 + pre-UEFI sheng-selector) or Fastboot (via SPMI SDAM 0x7148):
  - Installs firmware/drivers/ShengUfsBlockIoDxe into uefi-sheng
  - Maps GCC/UFS MMIO and makes FDT initrd optional in uefi-sheng MemoryMapLib.c
  - Wires ShengBootFlag.h + action="android" and action="fastboot" into UniXNULib
  - Adds [ui] background BMP support to UniXNULib (Ui.c/UiOcLike.c/Config.c)
  - Adds the esp dual-slot OTA guard to UniXNULib Config.c: counts
    unconfirmed trial boots in \\EFI\\boot-state and, after max_failures
    (default 2), defaults the menu to the previous version (xnu-prev).
    See scripts/esp-ota/README.md; disable with --no-ota-guard.
  - Patches ShengUfs/RootLayout.h to prefer a dedicated partition label (default: unixnu)
"""
from __future__ import annotations

import argparse
from pathlib import Path
import shutil

DEVICE_ROOT = Path(__file__).resolve().parents[1]

SPMI_HELPER_C = r'''
#include "ShengBootFlag.h"

#define SHENG_SPMI_CORE    0x0C400000ULL
#define SHENG_SPMI_CNFG    0x0C42D000ULL
#define SHENG_SPMI_OBSV    0x0C440000ULL
#define SHENG_SPMI_CHNL    0x0C500000ULL
#define SHENG_CH_CMD       0x00ULL
#define SHENG_CH_STATUS    0x08ULL
#define SHENG_CH_WDATA0    0x10ULL
#define SHENG_CH_RDATA0    0x18ULL
#define SHENG_ST_DONE      0x1U
#define SHENG_ST_ERRORS    0xEU
#define SHENG_OP_WRITEL    0U
#define SHENG_OP_READL     1U

STATIC
UINT32
ShengRd32 (
  IN UINT64  Addr
  )
{
  return *(volatile UINT32 *)(UINTN)Addr;
}

STATIC
VOID
ShengWr32 (
  IN UINT64  Addr,
  IN UINT32  Val
  )
{
  *(volatile UINT32 *)(UINTN)Addr = Val;
}

STATIC
BOOLEAN
ShengSpmiFindSdam (
  OUT INT32   *OutApid,
  OUT UINT32  *OutOwner
  )
{
  UINT32  Ver;
  UINT32  Count;
  UINT32  Idx;
  INT32   BestApid;
  UINT32  BestOwner;

  Ver   = ShengRd32 (SHENG_SPMI_CORE);
  Count = ShengRd32 (SHENG_SPMI_CORE + 4) & 0x7FFU;
  if (((Ver >> 28) != 7U) || (Count == 0U) || (Count > 1024U)) {
    return FALSE;
  }

  BestApid  = -1;
  BestOwner = 0;
  for (Idx = 0; Idx < Count; Idx++) {
    UINT32  Map;
    UINT32  Owner;

    Map = ShengRd32 (SHENG_SPMI_CORE + 0x2000ULL + 4ULL * Idx);
    if ((Map == 0U) || (((Map >> 8) & 0xFFFU) != PIANO_BOOTFLAG_PPID)) {
      continue;
    }
    Owner = ShengRd32 (SHENG_SPMI_CNFG + 4ULL * Idx) & 7U;
    if ((BestApid < 0) || ((Owner == 0U) && (BestOwner != 0U))) {
      BestApid  = (INT32)Idx;
      BestOwner = Owner;
    }
  }

  if (BestApid < 0) {
    return FALSE;
  }

  *OutApid  = BestApid;
  *OutOwner = BestOwner;
  return TRUE;
}

STATIC
BOOLEAN
ShengSpmiPoll (
  IN UINT64  Ch
  )
{
  UINT32  Idx;

  for (Idx = 0; Idx < 1000; Idx++) {
    UINT32  St = ShengRd32 (Ch + SHENG_CH_STATUS);
    if ((St & SHENG_ST_DONE) != 0U) {
      return (St & SHENG_ST_ERRORS) == 0U;
    }
    gBS->Stall (1);
  }
  return FALSE;
}

STATIC
BOOLEAN
ShengSpmiRead8 (
  IN  INT32  Apid,
  IN  UINT8  Reg,
  OUT UINT8  *Val
  )
{
  UINT64  Ch;
  UINT32  Try;

  if (Apid < 0) {
    return FALSE;
  }
  Ch = SHENG_SPMI_OBSV + 0x20ULL * (UINT32)Apid;
  for (Try = 0; Try < 5; Try++) {
    ShengWr32 (Ch + SHENG_CH_CMD, (SHENG_OP_READL << 27) | ((UINT32)Reg << 4));
    MemoryFence ();
    if (ShengSpmiPoll (Ch)) {
      *Val = (UINT8)ShengRd32 (Ch + SHENG_CH_RDATA0);
      return TRUE;
    }
    gBS->Stall (500);
  }
  return FALSE;
}

STATIC
BOOLEAN
ShengSpmiWrite8 (
  IN INT32   Apid,
  IN UINT32  Owner,
  IN UINT8   Reg,
  IN UINT8   Val
  )
{
  UINT64  Ch;

  if ((Apid < 0) || (Owner != 0U)) {
    return FALSE;
  }
  Ch = SHENG_SPMI_CHNL + 0x1000ULL * (UINT32)Apid;
  ShengWr32 (Ch + SHENG_CH_WDATA0, Val);
  ShengWr32 (Ch + SHENG_CH_CMD, (SHENG_OP_WRITEL << 27) | ((UINT32)Reg << 4));
  MemoryFence ();
  return ShengSpmiPoll (Ch);
}

STATIC
VOID
ShengSetBootFlagAndReset (
  IN BOOLEAN  ToFastboot
  )
{
  INT32   Apid;
  UINT32  Owner;
  UINT8   Old;
  UINT8   Back;

  if (ShengSpmiFindSdam (&Apid, &Owner)) {
    if (ToFastboot) {
      Old = 0;
      if (ShengSpmiRead8 (Apid, 0x48, &Old)) {
        (VOID)ShengSpmiWrite8 (Apid, Owner, 0x48, (UINT8)((Old & 1U) | (0x02U << 1)));
      }
    } else {
      unsigned  Next;
      Old = 0;
      if (ShengSpmiRead8 (Apid, (UINT8)PIANO_BOOTFLAG_OFFSET, &Old) &&
          (piano_bootflag_apply (Old, PIANO_REQ_ONCE_ANDROID, &Next) == 0))
      {
        (VOID)ShengSpmiWrite8 (Apid, Owner, (UINT8)PIANO_BOOTFLAG_OFFSET, (UINT8)Next);
        Back = 0xFF;
        (VOID)ShengSpmiRead8 (Apid, (UINT8)PIANO_BOOTFLAG_OFFSET, &Back);
      }
    }
  }

  gRT->ResetSystem (EfiResetCold, EFI_SUCCESS, 0, NULL);
}
'''



BACKGROUND_C = r'''
//
// [ui] background: optional 24-bit uncompressed BMP on the config volume
// (path relative to \EFI\UniXNU), scaled cover-crop to the panel once and
// cached in the UI struct for the menu's lifetime. Any failure (missing
// file, unsupported BMP, allocation) falls back to the solid background.
//
STATIC
UINT16
BgLe16 (
  IN CONST UINT8  *P
  )
{
  return (UINT16)(P[0] | ((UINT16)P[1] << 8));
}

STATIC
UINT32
BgLe32 (
  IN CONST UINT8  *P
  )
{
  return (UINT32)P[0] | ((UINT32)P[1] << 8) | ((UINT32)P[2] << 16) | ((UINT32)P[3] << 24);
}

STATIC
VOID
LoadBackground (
  IN UNIXNU_UI      *Ui,
  IN UNIXNU_CONFIG  *Config
  )
{
  UINT8                           *Bmp;
  UINTN                           Size;
  UINT32                          DataOff;
  INT32                           SrcW;
  INT32                           SrcH;
  UINTN                           Rows;
  UINTN                           Stride;
  UINTN                           CropW;
  UINTN                           CropH;
  UINTN                           CropX;
  UINTN                           CropY;
  UINTN                           X;
  UINTN                           Y;
  EFI_GRAPHICS_OUTPUT_BLT_PIXEL   *Pixels;

  Ui->BackgroundTried = TRUE;
  if ((Config->Background == NULL) || (Config->Volume == NULL) ||
      (Ui->Width == 0) || (Ui->Height == 0) ||
      ((UINT64)Ui->Width * Ui->Height > (64ULL << 20)))
  {
    return;
  }

  Bmp = NULL;
  if (EFI_ERROR (UniXNUReadFile (Config->Volume, Config->Background, (VOID **)&Bmp, &Size)) ||
      (Bmp == NULL) || (Size < 54) || (Bmp[0] != 'B') || (Bmp[1] != 'M'))
  {
    if (Bmp != NULL) {
      FreePool (Bmp);
    }
    return;
  }

  DataOff = BgLe32 (Bmp + 10);
  SrcW    = (INT32)BgLe32 (Bmp + 18);
  SrcH    = (INT32)BgLe32 (Bmp + 22);
  Rows    = (SrcH < 0) ? (UINTN)(-(INT64)SrcH) : (UINTN)SrcH;
  Stride  = (((UINTN)MAX (SrcW, 0) * 3) + 3) & ~(UINTN)3;
  if ((BgLe32 (Bmp + 14) < 40) || (SrcW <= 0) || (SrcW > 8192) ||
      (Rows == 0) || (Rows > 8192) || (BgLe16 (Bmp + 26) != 1) ||
      (BgLe16 (Bmp + 28) != 24) || (BgLe32 (Bmp + 30) != 0) ||
      (DataOff < 54) || ((UINT64)DataOff + (UINT64)Stride * Rows > Size))
  {
    FreePool (Bmp);
    return;
  }

  //
  // Cover-crop: largest centered source rectangle with the panel aspect.
  //
  if ((UINT64)SrcW * Ui->Height > (UINT64)Rows * Ui->Width) {
    CropH = Rows;
    CropW = (UINTN)(((UINT64)Rows * Ui->Width) / Ui->Height);
  } else {
    CropW = (UINTN)SrcW;
    CropH = (UINTN)(((UINT64)SrcW * Ui->Height) / Ui->Width);
  }
  CropW = MAX (CropW, 1);
  CropH = MAX (CropH, 1);
  CropX = ((UINTN)SrcW - CropW) / 2;
  CropY = (Rows - CropH) / 2;

  Pixels = AllocatePool ((UINTN)Ui->Width * Ui->Height * sizeof (EFI_GRAPHICS_OUTPUT_BLT_PIXEL));
  if (Pixels == NULL) {
    FreePool (Bmp);
    return;
  }

  for (Y = 0; Y < Ui->Height; Y++) {
    UINTN        SrcRow = CropY + (UINTN)(((UINT64)Y * CropH) / Ui->Height);
    UINTN        FileRow = (SrcH < 0) ? SrcRow : (Rows - 1 - SrcRow);
    CONST UINT8  *Row = Bmp + DataOff + FileRow * Stride;
    for (X = 0; X < Ui->Width; X++) {
      UINTN                           SrcCol = CropX + (UINTN)(((UINT64)X * CropW) / Ui->Width);
      CONST UINT8                     *Px = Row + SrcCol * 3;
      EFI_GRAPHICS_OUTPUT_BLT_PIXEL   *Out = &Pixels[Y * Ui->Width + X];
      Out->Blue     = Px[0];
      Out->Green    = Px[1];
      Out->Red      = Px[2];
      Out->Reserved = 0;
    }
  }

  FreePool (Bmp);
  Ui->BackgroundPixels = Pixels;
}

BOOLEAN
UniXNUUiDrawBackgroundRect (
  IN UNIXNU_UI  *Ui,
  IN UINTN      X,
  IN UINTN      Y,
  IN UINTN      W,
  IN UINTN      H
  )
{
  if ((Ui->BackgroundPixels == NULL) || (X >= Ui->Width) || (Y >= Ui->Height)) {
    return FALSE;
  }

  W = MIN (W, Ui->Width - X);
  H = MIN (H, Ui->Height - Y);
  Ui->Gop->Blt (
             Ui->Gop,
             Ui->BackgroundPixels,
             EfiBltBufferToVideo,
             X,
             Y,
             X,
             Y,
             W,
             H,
             Ui->Width * sizeof (EFI_GRAPHICS_OUTPUT_BLT_PIXEL)
             );
  return TRUE;
}

VOID
UniXNUUiDrawBackground (
  IN UNIXNU_UI      *Ui,
  IN UNIXNU_CONFIG  *Config
  )
{
  if (!Ui->BackgroundTried) {
    LoadBackground (Ui, Config);
  }

  if (!UniXNUUiDrawBackgroundRect (Ui, 0, 0, Ui->Width, Ui->Height)) {
    FillRect (Ui, 0, 0, Ui->Width,
              Ui->Height, mBackground);
  }
}
'''


OTA_GUARD_C = r'''
//
// esp dual-slot OTA guard (scripts/esp-ota/ in UniXNU-sheng-dual).
//
// prepare-next.sh stages a new bundle as a trial: the menu defaults to
// the new entry, the previous version stays bootable as a fallback entry
// (xnu-prev, kernel under \EFI.prev), and \EFI\boot-state records
// state=trial with an attempt counter. Each arrival at the menu during
// a trial increments the counter in place (fixed-width format, same byte
// length, so no truncate is needed); once attempts exceeds max_failures
// (2 failed trial boots), this boot defaults to the fallback entry and
// the state becomes rolled-back. promote.sh (run after the trial reaches
// the desktop) sets state=stable and counting stops. A missing or
// unrecognised state file is a no-op and is never overwritten.
//
// Counting menu arrivals, not kernel launches, is deliberate: it needs
// no success signal from macOS, at the cost of also counting a boot
// where the user picks Android from the menu. The scripts' README tells
// the user to promote promptly after a successful trial boot.
//
// Credit: two-failure automatic fallback follows the BootGuard idea in
// Snapdragon8Elite-Hackintosh (MIT) and OPPO Pad Mini's dual-slot OTA
// (BSD-2-Clause-Patent); this implementation is original to this repo.
// NOTE: UniXNULib is read-only by design (Volume.c); this guard is the
// one place that writes, and only to \EFI\boot-state / \EFI\boot-count
// on the config volume. If the write fails, the in-memory fallback for
// this boot still applies, but counting may not persist (logged).
//
#define SHENG_OTA_STATE_PATH  L"\\EFI\\boot-state"
#define SHENG_OTA_COUNT_PATH  L"\\EFI\\boot-count"

STATIC
BOOLEAN
ShengOtaWriteFile (
  IN EFI_HANDLE    Volume,
  IN CONST CHAR16  *Path,
  IN CONST CHAR8   *Data,
  IN UINTN         Size
  )
{
  EFI_SIMPLE_FILE_SYSTEM_PROTOCOL  *Fs;
  EFI_FILE_PROTOCOL                *Root;
  EFI_FILE_PROTOCOL                *File;
  UINTN                            Written;

  if (EFI_ERROR (gBS->HandleProtocol (Volume, &gEfiSimpleFileSystemProtocolGuid, (VOID **)&Fs)) ||
      EFI_ERROR (Fs->OpenVolume (Fs, &Root)))
  {
    return FALSE;
  }

  if (EFI_ERROR (Root->Open (Root, &File, (CHAR16 *)Path, EFI_FILE_MODE_READ | EFI_FILE_MODE_WRITE, 0))) {
    Root->Close (Root);
    return FALSE;
  }

  Written = Size;
  if (EFI_ERROR (File->SetPosition (File, 0)) ||
      EFI_ERROR (File->Write (File, &Written, (VOID *)Data)) ||
      (Written != Size) ||
      EFI_ERROR (File->Flush (File)))
  {
    File->Close (File);
    Root->Close (Root);
    return FALSE;
  }

  File->Close (File);
  Root->Close (Root);
  return TRUE;
}

STATIC
BOOLEAN
ShengOtaParseDigit (
  IN  CONST CHAR8  *Text,
  IN  CONST CHAR8  *Key,
  OUT UINTN        *Value
  )
{
  CONST CHAR8  *P = AsciiStrStr (Text, Key);

  if ((P == NULL) || (P[AsciiStrLen (Key)] < '0') || (P[AsciiStrLen (Key)] > '9')) {
    return FALSE;
  }

  *Value = (UINTN)(P[AsciiStrLen (Key)] - '0');
  return TRUE;
}

STATIC
VOID
ShengOtaParseId (
  IN  CONST CHAR8  *Text,
  IN  CONST CHAR8  *Key,
  IN  CONST CHAR8  *Fallback,
  OUT CHAR8        *Out,
  IN  UINTN        OutSize
  )
{
  CONST CHAR8  *P;
  UINTN        Index = 0;

  if (OutSize == 0) {
    return;
  }

  Out[0]            = '\0';
  Out[OutSize - 1]  = '\0';
  P                 = AsciiStrStr (Text, Key);

  if (P != NULL) {
    P += AsciiStrLen (Key);
    while ((P[Index] != '\0') && (P[Index] != ' ') && (P[Index] != '\t') &&
           (P[Index] != '\r') && (P[Index] != '\n') && (Index + 1 < OutSize))
    {
      Out[Index] = P[Index];
      Index++;
    }
  }

  Out[Index] = '\0';
  if (Index == 0) {
    AsciiStrCpyS (Out, OutSize, Fallback);
  }

  //
  // Belt and braces: whatever the copy above did, the result is
  // NUL-terminated inside Out[0..OutSize-1].
  //
  Out[OutSize - 1] = '\0';
}

STATIC
VOID
ShengOtaBootGuard (
  IN OUT UNIXNU_CONFIG  *Config
  )
{
  CHAR8        *Text;
  CHAR8        StateText[513];
  UINTN        Size;
  UINTN        CopyIndex;
  UINTN        Attempts;
  UINTN        MaxFailures;
  CHAR8        DefaultId[32];
  CHAR8        FallbackId[32];
  CONST CHAR8  *TargetId;
  BOOLEAN      RolledBack;
  BOOLEAN      Switched;
  UINTN        Index;
  CHAR8        Out[192];
  CHAR8        Count[3];
  UINTN        Pad;

  if ((Config->Volume == NULL) || (Config->EntryCount == 0)) {
    return;
  }

  Text = NULL;
  if (EFI_ERROR (UniXNUReadFile (Config->Volume, SHENG_OTA_STATE_PATH, (VOID **)&Text, &Size)) ||
      (Text == NULL))
  {
    return;
  }

  if ((Size == 0) || (Size > 512)) {
    UniXNULog ("ota: ignoring unrecognised boot-state (%u bytes)", (UINT32)Size);
    FreePool (Text);
    return;
  }

  //
  // Copy into a local buffer and force the NUL terminator ourselves.
  // UniXNUReadFile happens to allocate one spare zero byte today, but
  // the string scans below must not depend on that: a boot-state file
  // without a terminator must never be read past its end.
  //
  for (CopyIndex = 0; CopyIndex < Size; CopyIndex++) {
    StateText[CopyIndex] = Text[CopyIndex];
  }

  StateText[Size]                = '\0';
  StateText[sizeof (StateText) - 1] = '\0';
  FreePool (Text);
  Text = StateText;

  if (AsciiStrStr (Text, "state=") == NULL) {
    UniXNULog ("ota: ignoring unrecognised boot-state (%u bytes)", (UINT32)Size);
    return;
  }

  if (AsciiStrStr (Text, "state=trial") == NULL) {
    return;
  }

  Attempts = 0;
  (VOID)ShengOtaParseDigit (Text, "attempts=", &Attempts);
  MaxFailures = 2;
  if (!ShengOtaParseDigit (Text, "max_failures=", &MaxFailures) || (MaxFailures == 0)) {
    MaxFailures = 2;
  }

  ShengOtaParseId (Text, "default_id=", "xnu", DefaultId, sizeof (DefaultId));
  ShengOtaParseId (Text, "fallback_id=", "xnu-prev", FallbackId, sizeof (FallbackId));
  DefaultId[sizeof (DefaultId) - 1]   = '\0';
  FallbackId[sizeof (FallbackId) - 1] = '\0';

  if (Attempts < 9) {
    Attempts++;
  }

  RolledBack = (Attempts > MaxFailures);
  TargetId   = RolledBack ? FallbackId : DefaultId;

  Switched = FALSE;
  for (Index = 0; Index < Config->EntryCount; Index++) {
    if ((Config->Entries[Index].Id != NULL) &&
        (AsciiStrCmp (Config->Entries[Index].Id, TargetId) == 0) &&
        (Config->Entries[Index].Confirm == NULL))
    {
      Config->DefaultIndex = Index;
      Switched             = TRUE;
      break;
    }
  }

  if (!Switched) {
    UniXNULog ("ota: entry '%a' not found; keeping menu default", TargetId);
  }

  //
  // Only a rollback that actually switched the default may be recorded
  // as rolled-back. If the fallback entry is missing (or needs
  // confirmation), stay in state=trial so the next boot retries the
  // fallback instead of silently giving up on it.
  //
  if (RolledBack && !Switched) {
    UniXNULog ("ota: WARNING fallback entry '%a' unavailable; staying in trial state",
               FallbackId);
    RolledBack = FALSE;
  }

  if (RolledBack) {
    AsciiStrCpyS (Config->Notice, sizeof (Config->Notice),
                  "OTA trial failed: booting previous version");
    Config->Notice[sizeof (Config->Notice) - 1] = '\0';
    UniXNULog ("ota: %u unconfirmed trial boots (max %u), defaulting to '%a'",
               (UINT32)Attempts, (UINT32)MaxFailures, FallbackId);
  } else if (Attempts > MaxFailures) {
    UniXNULog ("ota: %u unconfirmed trial boots (max %u) but fallback unavailable; "
               "keeping menu default, state stays trial",
               (UINT32)Attempts, (UINT32)MaxFailures);
  } else {
    UniXNULog ("ota: trial boot %u of %u, defaulting to '%a'",
               (UINT32)Attempts, (UINT32)MaxFailures, DefaultId);
  }

  //
  // Rewrite boot-state in the fixed-width format the scripts write
  // (state padded to 12 chars), so the length never changes.
  //
  AsciiSPrint (Out, sizeof (Out), "state=%a", RolledBack ? "rolled-back" : "trial");
  for (Pad = AsciiStrLen (Out); Pad < 18; Pad++) {
    AsciiStrCatS (Out, sizeof (Out), " ");
  }

  AsciiSPrint (Out + AsciiStrLen (Out), sizeof (Out) - AsciiStrLen (Out),
               "\nattempts=%u\nmax_failures=%u\ndefault_id=%a\nfallback_id=%a\n",
               (UINT32)Attempts, (UINT32)MaxFailures, DefaultId, FallbackId);
  Out[sizeof (Out) - 1] = '\0';
  if (!ShengOtaWriteFile (Config->Volume, SHENG_OTA_STATE_PATH, Out, AsciiStrLen (Out))) {
    UniXNULog ("ota: WARNING could not write boot-state; attempt count may not persist");
  }

  Count[0] = (CHAR8)('0' + Attempts);
  Count[1] = '\n';
  Count[2] = '\0';
  (VOID)ShengOtaWriteFile (Config->Volume, SHENG_OTA_COUNT_PATH, Count, 2);
}

'''



# ---------------------------------------------------------------------------
# Strict patch engine (S12/S13)
#
# Every anchor must occur exactly `count` times in the pristine file
# (count is 1 unless a call site is genuinely duplicated upstream, e.g.
# the two full-frame FillRect calls in Ui.c). 0 or >count occurrences is
# a hard error: the upstream tree moved and guessing would corrupt it.
#
# Applied state is recognised by the exact replacement text (the
# "signature"): re-running on a patched tree is a no-op and never
# injects a second copy. A signature count between 1 and count-1, a
# signature count above count (double injection), extra anchor copies
# next to an applied signature, or a leftover fragment of a large
# injection (partial_signatures: helper names from an interrupted or
# older-version patch) are all hard errors.
#
# Items are grouped by feature. Within one group the tree must be
# either fully pristine or fully patched; a mix is a partial
# application and stops the run before anything is written. Between
# groups resuming is allowed (e.g. enabling the OTA guard on a tree
# previously patched with --no-ota-guard). All groups are preflighted
# before any file is written, replacements are simulated in memory and
# post-checked, and each file is replaced atomically.
# ---------------------------------------------------------------------------

import os


# Plain classes, not dataclasses: CI loads this file via importlib
# without registering it in sys.modules, which breaks @dataclass.
class PatchItem:
    __slots__ = ("group", "path", "old", "new", "label", "count",
                 "partial_signatures")

    def __init__(self, group, path, old, new, label, count=1,
                 partial_signatures=()):
        self.group = group
        self.path = path
        self.old = old
        self.new = new
        self.label = label
        self.count = count
        # Fragments that only exist once this item (or an older version
        # of it) has been injected. Present without the full signature
        # means a partial / legacy application: refuse to inject again.
        self.partial_signatures = partial_signatures

    @property
    def expected_old_after(self) -> int:
        # Anchors contained in their own replacement (e.g. an added line
        # after the anchor line) remain visible exactly this many times.
        return self.count * self.new.count(self.old)


class FileCopy:
    __slots__ = ("src", "dst", "label")

    def __init__(self, src, dst, label):
        self.src = src
        self.dst = dst
        self.label = label


def _classify(item: PatchItem, text: str) -> str:
    """Return 'applied' or 'pending'; raise SystemExit on any ambiguity."""
    sig = text.count(item.new)
    anchors = text.count(item.old)
    if sig == item.count:
        if anchors != item.expected_old_after:
            raise SystemExit(
                f"error: {item.path}: {item.label}: patch is present but found "
                f"{anchors} anchor copies (expected {item.expected_old_after}); "
                "tree is partially patched or upstream changed. "
                "Restore a pristine tree and re-run."
            )
        return "applied"
    if sig == 0:
        for fragment in item.partial_signatures:
            if fragment in text:
                raise SystemExit(
                    f"error: {item.path}: {item.label}: found fragment "
                    f"{fragment!r} but not the full patch; partial or "
                    "older-version application. Restore a pristine tree "
                    "and re-run (refusing to inject a second copy)."
                )
        if anchors != item.count:
            raise SystemExit(
                f"error: {item.path}: expected {item.count} match(es) for "
                f"{item.label}, found {anchors}; upstream anchor moved or "
                "is ambiguous. Refusing to guess."
            )
        return "pending"
    raise SystemExit(
        f"error: {item.path}: {item.label}: found {sig} copies of the "
        f"patched text (expected 0 or {item.count}); partial or double "
        "application. Restore a pristine tree and re-run."
    )


def apply_plan(items: list[PatchItem], copies: list[FileCopy]) -> None:
    """Preflight every item, then apply pending ones. Nothing is
    written if preflight fails."""
    for copy in copies:
        if not copy.src.is_file():
            raise SystemExit(f"error: {copy.label}: source file missing: {copy.src}")

    texts: dict[Path, str] = {}
    for item in items:
        if item.path not in texts:
            if not item.path.is_file():
                raise SystemExit(f"error: {item.label}: file not found: {item.path}")
            texts[item.path] = item.path.read_text(encoding="utf-8")

    states: dict[str, set[str]] = {}
    pending: list[PatchItem] = []
    for item in items:
        state = _classify(item, texts[item.path])
        states.setdefault(item.group, set()).add(state)
        if state == "pending":
            pending.append(item)
    for group, seen in states.items():
        if len(seen) > 1:
            labels = [i.label for i in items if i.group == group]
            raise SystemExit(
                f"error: patch group {group!r} is partially applied "
                f"(items: {', '.join(labels)}). Restore a pristine tree "
                "for this component and re-run; refusing to patch on top "
                "of a half-applied group."
            )

    # Simulate all pending replacements in memory first.
    for item in pending:
        text = texts[item.path]
        if text.count(item.old) != item.count:
            raise SystemExit(
                f"error: {item.path}: {item.label}: anchor count changed "
                f"during patching (found {text.count(item.old)}, expected "
                f"{item.count}); nothing was written."
            )
        texts[item.path] = text.replace(item.old, item.new, item.count)

    # Post-check every item against the final in-memory text.
    for item in items:
        text = texts[item.path]
        if text.count(item.new) != item.count or text.count(item.old) != item.expected_old_after:
            raise SystemExit(
                f"error: {item.path}: {item.label}: post-patch verification "
                f"failed (patched copies={text.count(item.new)}, anchors="
                f"{text.count(item.old)}); nothing was written."
            )

    # Whole-file copies (driver sources, boot-flag header). Idempotent:
    # same content every run; verified byte-for-byte after copying.
    for copy in copies:
        copy.dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(copy.src, copy.dst)
        if copy.dst.read_bytes() != copy.src.read_bytes():
            raise SystemExit(f"error: {copy.label}: copy verification failed: {copy.dst}")

    changed = {item.path for item in pending}
    for path in sorted(changed):
        tmp = path.with_name(path.name + ".multiboot-tmp")
        tmp.write_text(texts[path], encoding="utf-8", newline="\n")
        shutil.copymode(path, tmp)
        os.replace(tmp, path)


def _ota_guard_items(unilib: Path) -> list[PatchItem]:
    """esp dual-slot OTA guard: count trial boots in Config.c (strict anchors).

    Anchors verified against companion-pins core commit
    114d5fa7cfd0a8108a5c40e95dea0fd6c6aa1197 (package/UniXNUPkg/Library/
    UniXNULib/Config.c): each occurs exactly once there.
    """
    config_c = unilib / "Config.c"
    return [
        PatchItem(
            "unixnu-ota-guard", config_c,
            "VOID\nUniXNUConfigLoad (\n",
            OTA_GUARD_C + "VOID\nUniXNUConfigLoad (\n",
            "Config.c OTA guard helper",
            partial_signatures=("ShengOtaBootGuard", "SHENG_OTA_STATE_PATH"),
        ),
        PatchItem(
            "unixnu-ota-guard", config_c,
            "        Config->DefaultIndex = Safe;\n"
            "        break;\n"
            "      }\n"
            "    }\n"
            "  }\n"
            "}\n",
            "        Config->DefaultIndex = Safe;\n"
            "        break;\n"
            "      }\n"
            "    }\n"
            "  }\n"
            "\n"
            "  ShengOtaBootGuard (Config);\n"
            "}\n",
            "Config.c OTA guard call",
            partial_signatures=("ShengOtaBootGuard (Config);",),
        ),
    ]


def _background_items(unilib: Path) -> list[PatchItem]:
    """[ui] background="background.bmp": BMP boot-menu background (strict anchors)."""
    g = "unixnu-background"
    internal_h = unilib / "Internal.h"
    config_c = unilib / "Config.c"
    ui_c = unilib / "Ui.c"
    oc_c = unilib / "UiOcLike.c"
    return [
        PatchItem(
            g, internal_h,
            "  CHAR16         *Title;\n  UINTN          Scale;",
            "  CHAR16         *Title;\n"
            "  CHAR16         *Background;       ///< [ui] background BMP path, NULL = solid.\n"
            "  UINTN          Scale;",
            "Internal.h config Background",
            partial_signatures=("CHAR16         *Background;",),
        ),
        PatchItem(
            g, internal_h,
            "  CHAR16                          SourceHint[96];   ///< Cached config source label for footer.\n} UNIXNU_UI;",
            "  CHAR16                          SourceHint[96];   ///< Cached config source label for footer.\n"
            "  EFI_GRAPHICS_OUTPUT_BLT_PIXEL   *BackgroundPixels; ///< Panel-sized cached background, NULL = solid.\n"
            "  BOOLEAN                         BackgroundTried;   ///< Background load attempted (once).\n"
            "} UNIXNU_UI;",
            "Internal.h UI background cache",
            partial_signatures=("BackgroundPixels", "BackgroundTried"),
        ),
        PatchItem(
            g, internal_h,
            "VOID\nUniXNUUiDrawFrame (\n  IN UNIXNU_UI      *Ui,\n  IN UNIXNU_CONFIG  *Config\n  );\n",
            "VOID\nUniXNUUiDrawFrame (\n  IN UNIXNU_UI      *Ui,\n  IN UNIXNU_CONFIG  *Config\n  );\n"
            "\n"
            "//\n"
            "// [ui] background BMP (Ui.c): draw the full-panel background (loading and\n"
            "// caching it on first use, solid-color fallback), or redraw one region of\n"
            "// the cached image. Rect returns FALSE when no image is cached.\n"
            "//\n"
            "VOID\n"
            "UniXNUUiDrawBackground (\n"
            "  IN UNIXNU_UI      *Ui,\n"
            "  IN UNIXNU_CONFIG  *Config\n"
            "  );\n"
            "\n"
            "BOOLEAN\n"
            "UniXNUUiDrawBackgroundRect (\n"
            "  IN UNIXNU_UI  *Ui,\n"
            "  IN UINTN      X,\n"
            "  IN UINTN      Y,\n"
            "  IN UINTN      W,\n"
            "  IN UINTN      H\n"
            "  );\n",
            "Internal.h background prototypes",
            partial_signatures=("UniXNUUiDrawBackground",),
        ),
        PatchItem(
            g, config_c,
            '  Config->Title   = UniXNUAsciiToUnicode (TomlGetString (Ui, "title", "UniXNU"));\n',
            '  Config->Title   = UniXNUAsciiToUnicode (TomlGetString (Ui, "title", "UniXNU"));\n'
            # S21: MakePath returns NULL for a NULL path at the pinned core
            # commit, but do not rely on it (an empty string would resolve
            # to the config directory): only call it with a real path, and
            # keep Background NULL (= solid colour) otherwise. A NULL
            # return from MakePath (allocation failure) is also safe:
            # LoadBackground checks Background for NULL before use.
            "  {\n"
            '    CONST CHAR8  *BackgroundPath = TomlGetString (Ui, "background", NULL);\n'
            "\n"
            "    Config->Background = ((BackgroundPath == NULL) || (BackgroundPath[0] == '\\0'))\n"
            "                           ? NULL\n"
            "                           : MakePath (UNIXNU_CONFIG_DIR, BackgroundPath);\n"
            "  }\n",
            "Config.c [ui] background",
            partial_signatures=(
                "Config->Background",
                'MakePath (UNIXNU_CONFIG_DIR, TomlGetString (Ui, "background", NULL))',
            ),
        ),
        PatchItem(
            g, ui_c,
            "  Ui->Gop->Blt (Ui->Gop, &Color, EfiBltVideoFill, 0, 0, X, Y, W, H, 0);\n}\n",
            "  Ui->Gop->Blt (Ui->Gop, &Color, EfiBltVideoFill, 0, 0, X, Y, W, H, 0);\n}\n" + BACKGROUND_C,
            "Ui.c background loader",
            partial_signatures=("LoadBackground (", "UniXNUUiDrawBackgroundRect ("),
        ),
        PatchItem(
            g, ui_c,
            "  FillRect (Ui, 0, 0, Ui->Width, Ui->Height, mBackground);\n",
            "  UniXNUUiDrawBackground (Ui, Config);\n",
            "Ui.c full-frame background",
            count=2,
        ),
        PatchItem(
            g, ui_c,
            "  FillRect (Ui, 0, Y, Ui->Width, PORTRAIT_STATUS_ROWS * Pitch, mBackground);\n",
            "  if (!UniXNUUiDrawBackgroundRect (Ui, 0, Y, Ui->Width, PORTRAIT_STATUS_ROWS * Pitch)) {\n"
            "    FillRect (Ui, 0, Y, Ui->Width, PORTRAIT_STATUS_ROWS * Pitch, mBackground);\n"
            "  }\n",
            "Ui.c portrait status background",
        ),
        PatchItem(
            g, ui_c,
            "  FillRect (Ui, 0, Y, Ui->Width, Ch, mBackground);\n",
            "  if (!UniXNUUiDrawBackgroundRect (Ui, 0, Y, Ui->Width, Ch)) {\n"
            "    FillRect (Ui, 0, Y, Ui->Width, Ch, mBackground);\n"
            "  }\n",
            "Ui.c status background",
        ),
        PatchItem(
            g, oc_c,
            "  FillRect (Ui, 0, 0, Ui->Width, Ui->Height, mBackground);\n",
            "  UniXNUUiDrawBackground (Ui, Config);\n",
            "UiOcLike.c full-frame background",
        ),
        PatchItem(
            g, oc_c,
            "    FillRect (Ui, 0, Y, Ui->Width, ClearH, mBackground);\n",
            "    if (!UniXNUUiDrawBackgroundRect (Ui, 0, Y, Ui->Width, ClearH))\n"
            "      FillRect (Ui, 0, Y, Ui->Width, ClearH, mBackground);\n",
            "UiOcLike.c status background",
            count=2,
        ),
        PatchItem(
            g, oc_c,
            "  FillRect (Ui, 0, Y, Ui->Width, Line2ClearHeight (Ui), mBackground);\n",
            "  if (!UniXNUUiDrawBackgroundRect (Ui, 0, Y, Ui->Width, Line2ClearHeight (Ui))) {\n"
            "    FillRect (Ui, 0, Y, Ui->Width, Line2ClearHeight (Ui), mBackground);\n"
            "  }\n",
            "UiOcLike.c line2 background",
        ),
    ]


def _uefi_items(uefi: Path) -> tuple[list[PatchItem], list[FileCopy]]:
    g = "uefi-sheng"
    src_drv = DEVICE_ROOT / "firmware/drivers/ShengUfsBlockIoDxe"
    dst_drv = uefi / "Platforms/Xiaomi/shengPkg/Drivers/ShengUfsBlockIoDxe"
    copies = [
        FileCopy(src_drv / fname, dst_drv / fname, f"ShengUfsBlockIoDxe {fname}")
        for fname in ("ShengUfsBlockIoDxe.c", "ShengUfsBlockIoDxe.inf")
    ]

    dsc = uefi / "Platforms/Xiaomi/shengPkg/sheng.dsc"
    dxe_inc = uefi / "Platforms/Xiaomi/shengPkg/Include/DXE.inc"
    mm_c = uefi / "Platforms/Xiaomi/shengPkg/Library/MemoryMapLib/MemoryMapLib.c"
    items = [
        PatchItem(
            g, dsc,
            "  UniXNUPkg/Driver/UniXNURamDiskDxe/UniXNURamDiskDxe.inf",
            "  UniXNUPkg/Driver/UniXNURamDiskDxe/UniXNURamDiskDxe.inf\n"
            "  shengPkg/Drivers/ShengUfsBlockIoDxe/ShengUfsBlockIoDxe.inf",
            "sheng.dsc ShengUfsBlockIoDxe",
            partial_signatures=("ShengUfsBlockIoDxe/ShengUfsBlockIoDxe.inf",),
        ),
        PatchItem(
            g, dxe_inc,
            "  INF UniXNUPkg/Driver/UniXNURamDiskDxe/UniXNURamDiskDxe.inf",
            "  INF UniXNUPkg/Driver/UniXNURamDiskDxe/UniXNURamDiskDxe.inf\n"
            "  INF shengPkg/Drivers/ShengUfsBlockIoDxe/ShengUfsBlockIoDxe.inf",
            "DXE.inc ShengUfsBlockIoDxe",
            partial_signatures=("ShengUfsBlockIoDxe/ShengUfsBlockIoDxe.inf",),
        ),
    ]
    # MemoryMapLib anchors verified unique at the pinned uefi-sheng
    # commit. The two "for (... ARRAY_SIZE (Inputs))" loops are told
    # apart by their following line / preceding assignment, so each
    # anchor occurs exactly once (previously the print-loop anchor
    # matched twice and silently depended on patch order, and a missing
    # anchor was silently skipped).
    mm_subs = [
        (
            '  {"IPC_ROUTER_TOP", 0x00400000, 0x00100000, AddDev, MMAP_IO, UNCACHEABLE, MmIO, NS_DEVICE},',
            '  {"GCC", 0x00100000, 0x00200000, AddDev, MMAP_IO, UNCACHEABLE, MmIO, NS_DEVICE},\n'
            '  {"UFS", 0x01D80000, 0x00010000, AddDev, MMAP_IO, UNCACHEABLE, MmIO, NS_DEVICE},\n'
            '  {"IPC_ROUTER_TOP", 0x00400000, 0x00100000, AddDev, MMAP_IO, UNCACHEABLE, MmIO, NS_DEVICE},',
            "GCC/UFS MMIO",
        ),
        (
            "  SHENG_RAM_RANGE Inputs[2];\n",
            "  SHENG_RAM_RANGE Inputs[2];\n  UINTN InputCount = 0;\n",
            "Optional initrd InputCount",
        ),
        (
            "      FreeCount == 0 || !ShengInitrd (Fdt, &Inputs[0])) { return; }",
            "      FreeCount == 0) { return; }",
            "Optional initrd early exit",
        ),
        (
            "  Inputs[1] = (SHENG_RAM_RANGE){(UINT64)(UINTN)Fdt, (UINT64)(UINTN)Fdt + Total};\n"
            "  for (UINTN I = 0; I < ARRAY_SIZE (Inputs); I++) {",
            "  if (ShengInitrd (Fdt, &Inputs[InputCount])) { InputCount++; }\n"
            "  Inputs[InputCount++] = (SHENG_RAM_RANGE){(UINT64)(UINTN)Fdt, (UINT64)(UINTN)Fdt + Total};\n"
            "  for (UINTN I = 0; I < InputCount; I++) {",
            "Optional initrd append",
        ),
        (
            "        for (UINTN K = 0; K < ARRAY_SIZE (Inputs); K++) {",
            "        for (UINTN K = 0; K < InputCount; K++) {",
            "Optional initrd inner loop",
        ),
        (
            "  for (UINTN I = 0; I < ARRAY_SIZE (Inputs); I++) {\n"
            "    SHENG_RAM_RANGE Missing[SHENG_RANGE_LIMIT] = {Inputs[I]};",
            "  for (UINTN I = 0; I < InputCount; I++) {\n"
            "    SHENG_RAM_RANGE Missing[SHENG_RANGE_LIMIT] = {Inputs[I]};",
            "Optional initrd print loop",
        ),
    ]
    items += [PatchItem(g, mm_c, old, new, label) for old, new, label in mm_subs]
    return items, copies


def _unixnu_items(unixnu: Path, ota_guard: bool = True) -> tuple[list[PatchItem], list[FileCopy]]:
    unilib = unixnu / "package/UniXNUPkg/Library/UniXNULib"
    copies = [FileCopy(DEVICE_ROOT / "firmware/selector/bootflag.h",
                       unilib / "ShengBootFlag.h", "ShengBootFlag.h")]
    internal_h = unilib / "Internal.h"
    config_c = unilib / "Config.c"
    boot_c = unilib / "Boot.c"
    items = [
        PatchItem(
            "unixnu-action", internal_h,
            "  UniXNUActionTools\n} UNIXNU_ACTION;",
            "  UniXNUActionTools,\n  UniXNUActionAndroid,\n  UniXNUActionFastboot\n} UNIXNU_ACTION;",
            "Internal.h UNIXNU_ACTION",
            partial_signatures=("UniXNUActionAndroid", "UniXNUActionFastboot"),
        ),
        PatchItem(
            "unixnu-action", config_c,
            '    } else if (AsciiStrCmp (Action, "tools") == 0) {\n'
            '      Entry->Action = UniXNUActionTools;\n'
            '    } else {',
            '    } else if (AsciiStrCmp (Action, "tools") == 0) {\n'
            '      Entry->Action = UniXNUActionTools;\n'
            '    } else if (AsciiStrCmp (Action, "android") == 0) {\n'
            '      Entry->Action = UniXNUActionAndroid;\n'
            '    } else if (AsciiStrCmp (Action, "fastboot") == 0) {\n'
            '      Entry->Action = UniXNUActionFastboot;\n'
            '    } else {',
            "Config.c android/fastboot action",
            partial_signatures=('AsciiStrCmp (Action, "android")',
                                'AsciiStrCmp (Action, "fastboot")'),
        ),
    ]
    items += _background_items(unilib)
    if ota_guard:
        items += _ota_guard_items(unilib)
    items += [
        PatchItem(
            "unixnu-boot-actions", boot_c,
            '#include <Protocol/UniXNULoader.h>\n',
            '#include <Protocol/UniXNULoader.h>\n' + SPMI_HELPER_C,
            "Boot.c SPMI helper",
            partial_signatures=("ShengSetBootFlagAndReset", "ShengSpmiFindSdam"),
        ),
        PatchItem(
            "unixnu-boot-actions", boot_c,
            '    case UniXNUActionExit:\n'
            '      UniXNULog ("action: exit");\n'
            '      return EFI_SUCCESS;\n',
            '    case UniXNUActionExit:\n'
            '      UniXNULog ("action: exit");\n'
            '      return EFI_SUCCESS;\n'
            '    case UniXNUActionAndroid:\n'
            '      UniXNULog ("action: android (SPMI SDAM 0x7149)");\n'
            '      ShengSetBootFlagAndReset (FALSE);\n'
            '      break;\n'
            '    case UniXNUActionFastboot:\n'
            '      UniXNULog ("action: fastboot (SPMI SDAM 0x7148)");\n'
            '      ShengSetBootFlagAndReset (TRUE);\n'
            '      break;\n',
            "Boot.c RunAction android/fastboot",
            partial_signatures=("case UniXNUActionAndroid:", "case UniXNUActionFastboot:"),
        ),
    ]
    return items, copies


def _sheng_ufs_items(device: Path, part_label: str) -> list[PatchItem]:
    if part_label == "userdata":
        return []
    p = device / "drivers/ShengUfs/RootLayout.h"
    old_head = '  static const char wanted[] = "userdata";\n  bool found = false;'
    new_head = (
        f'  static const char wantedDual[] = "{part_label}";\n'
        '  static const char wanted[] = "userdata";\n'
        '  bool foundDual = false, found = false;\n'
        '  uint64_t dualFirst = 0, dualLast = 0;'
    )
    old_match = '    bool match = true;'
    new_match = (
        '    bool matchDual = true;\n'
        '    for (unsigned c = 0; c < sizeof (wantedDual); c++) {\n'
        '      if (entry[56 + 2 * c] != static_cast<uint8_t> (wantedDual[c]) || entry[57 + 2 * c] != 0) {\n'
        '        matchDual = false;\n'
        '        break;\n'
        '      }\n'
        '    }\n'
        '    if (matchDual) {\n'
        '      if (foundDual) {\n'
        f'        *why = "duplicate {part_label} partition";\n'
        '        return false;\n'
        '      }\n'
        '      dualFirst = le64 (entry + 32);\n'
        '      dualLast = le64 (entry + 40);\n'
        '      foundDual = true;\n'
        '    }\n'
        '    bool match = true;'
    )
    old_tail = '  if (!found || layout->userdataLast < layout->userdataFirst) {'
    new_tail = (
        '  if (foundDual) {\n'
        '    layout->userdataFirst = dualFirst;\n'
        '    layout->userdataLast = dualLast;\n'
        '    found = true;\n'
        '  }\n'
        '  if (!found || layout->userdataLast < layout->userdataFirst) {'
    )
    # A tree already patched for a *different* label has wantedDual /
    # foundDual fragments but not this label's signatures, so it is
    # reported as partial/legacy instead of silently keeping the old
    # label (the previous `if label in src: return` behaviour).
    return [
        PatchItem("sheng-ufs-label", p, old_head, new_head,
                  f"ShengUfs/RootLayout.h head ({part_label})",
                  partial_signatures=("wantedDual", "foundDual")),
        PatchItem("sheng-ufs-label", p, old_match, new_match,
                  f"ShengUfs/RootLayout.h match ({part_label})",
                  partial_signatures=("matchDual",)),
        PatchItem("sheng-ufs-label", p, old_tail, new_tail,
                  f"ShengUfs/RootLayout.h tail ({part_label})",
                  partial_signatures=("if (foundDual) {",)),
    ]


def patch_uefi_sheng(uefi: Path) -> None:
    items, copies = _uefi_items(uefi)
    apply_plan(items, copies)


def patch_unixnu_lib(unixnu: Path, ota_guard: bool = True) -> None:
    items, copies = _unixnu_items(unixnu, ota_guard=ota_guard)
    apply_plan(items, copies)


def patch_sheng_ufs(device: Path, part_label: str) -> None:
    apply_plan(_sheng_ufs_items(device, part_label), [])


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--unixnu", type=Path, required=True)
    ap.add_argument("--uefi", type=Path, required=True)
    ap.add_argument("--device", type=Path, default=DEVICE_ROOT)
    ap.add_argument("--macos-part", default="unixnu", help="GPT partition label for macOS (default: unixnu)")
    ap.add_argument("--no-ota-guard", action="store_true",
                    help="skip the esp dual-slot OTA trial counter (scripts/esp-ota/)")
    args = ap.parse_args(argv)
    # One combined plan: every anchor in every tree is preflighted
    # before anything is written anywhere.
    uefi_items, uefi_copies = _uefi_items(args.uefi)
    unixnu_items, unixnu_copies = _unixnu_items(args.unixnu, ota_guard=not args.no_ota_guard)
    items = uefi_items + unixnu_items + _sheng_ufs_items(args.device, args.macos_part)
    apply_plan(items, uefi_copies + unixnu_copies)
    print(f"PASS: multiboot patches applied (macos_part={args.macos_part}, ota_guard={not args.no_ota_guard})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
