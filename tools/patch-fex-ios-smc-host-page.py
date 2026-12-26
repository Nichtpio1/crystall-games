#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Track self-modifying code by the host's 16 KB page instead of the guest's 4 KB page.

The emulator write-protects the 4 KB pages it translated code from, so that it is told
when a program rewrites them. An iPhone or iPad only protects 16 KB at a time, and Wine
gives a host page the union of its four guest pages: one writable neighbour leaves the
whole host page writable. The program's store then raises no fault, and the old
translation keeps running. Minecraft Dungeons' start-up code rewrites itself in such
pages and ended in c0000005 ("[rwx-fault] ... trap: OFF").

- Arming protects every guest page of the host page that belongs to a writable code range.
- A store into any of them drops the translations of the whole host page, because all of
  it becomes writable. The block that is running counts as rewritten when it touches it.
- Hot pages (MADEIRA_SMC_HOT_PAGE) are host pages as well. They are on, with upstream's
  threshold of 64, unless the variable says otherwise: the larger page takes more faults.

The guest's own view of its memory and its code are not changed.
"""

from pathlib import Path
import sys

MARK = "smc-host-page-v1 crystall"
TRACKER_H = "Source/Windows/Common/InvalidationTracker.h"
TRACKER = "Source/Windows/Common/InvalidationTracker.cpp"
MODULE = "Source/Windows/ARM64EC/Module.cpp"

PAGE = "FEXCore::Utils::FEX_PAGE_"

EDITS = {
    TRACKER_H: [(
        """private:
#if !defined(ARCHITECTURE_arm64ec)
  // Lazy DEP-off promotion""",
        """  // smc-host-page-v1 crystall: what the host can write-protect at once. Wine gives a host page the
  // union of its guest pages' protections, so writes can only be trapped for all of them together.
#if defined(FEX_IOS_HOST) && defined(ARCHITECTURE_arm64ec)
  static constexpr uint64_t TrapPageSize = 0x4000;
#else
  static constexpr uint64_t TrapPageSize = FEXCore::Utils::FEX_PAGE_SIZE;
#endif
  static constexpr uint64_t TrapPageMask = ~(TrapPageSize - 1);

private:
#if !defined(ARCHITECTURE_arm64ec)
  // Lazy DEP-off promotion""")],
    TRACKER: [
        # A protection change by the guest that leaves the host page writable.
        ("""  const bool NeedsInvalidate = [&]() {
    std::unique_lock Lock(IntervalsLock);

    FEXCore::IntervalList<uint64_t>::Interval ProtInterval {AlignedBase, AlignedBase + AlignedSize};
""",
         """  // smc-host-page-v1 crystall: a page made writable takes the write trap off its host page.
  uint64_t DropBase = AlignedBase, DropSize = AlignedSize;
  const bool NeedsInvalidate = [&]() {
    std::unique_lock Lock(IntervalsLock);

    FEXCore::IntervalList<uint64_t>::Interval ProtInterval {AlignedBase, AlignedBase + AlignedSize};
    if (ProtIsWritable(Prot) && AlignedSize < (1ull << 30)) {
      const uint64_t HostBase = AlignedBase & TrapPageMask;
      const uint64_t HostEnd = (AlignedBase + AlignedSize + TrapPageSize - 1) & TrapPageMask;
      if (RWXIntervals.Intersect({HostBase, HostEnd})) {
        DropBase = HostBase;
        DropSize = HostEnd - HostBase;
      }
    }
"""),
        ("""  if (NeedsInvalidate) {
    // IntervalsLock cannot be held during invalidation
    InvalidateIntervalInternal(AlignedBase, AlignedSize);
  }
""",
         """  if (NeedsInvalidate) {
    // IntervalsLock cannot be held during invalidation
    InvalidateIntervalInternal(DropBase, DropSize);
  }
"""),
        # A trapped store.
        (f"    if (CountSMCWriteFault(FaultAddress & {PAGE}MASK)) {{", "    if (CountSMCWriteFault(FaultAddress & TrapPageMask)) {"),
        (f"                          FaultAddress & {PAGE}MASK, HotPageThreshold);",
         "                          FaultAddress & TrapPageMask, HotPageThreshold);"),
        (f"      InvalidateIntervalInternalLocked(FaultAddress & {PAGE}MASK, {PAGE}SIZE);",
         "      InvalidateIntervalInternalLocked(FaultAddress & TrapPageMask, TrapPageSize);"),
        # Hot pages.
        (f"""    return false;
  }}
  const auto Page = Address & {PAGE}MASK;
  for (uint32_t i = 0; i < Used; ++i) {{""",
         """    return false;
  }
  const auto Page = Address & TrapPageMask;
  for (uint32_t i = 0; i < Used; ++i) {"""),
        (f"HotFaults[(Page >> {PAGE}SHIFT) % HotFaultSlots]", "HotFaults[(Page / TrapPageSize) % HotFaultSlots]"),
        ("    if (Page && Page >= Begin && Page < End) {", "    if (Page && Page + TrapPageSize > Begin && Page < End) {"),
        # Arming, and a write the emulator is told about beforehand.
        ("""  const auto End = Address + Size;
  std::shared_lock Lock(IntervalsLock);

  if (SMCDetectionDisabled) {
    return false;
  }
""",
         """  // smc-host-page-v1 crystall: DropBase..DropEnd is the range whose write trap changes.
  const uint64_t DropBase = Address & TrapPageMask;
  const uint64_t DropEnd = (Address + Size + TrapPageSize - 1) & TrapPageMask;
  if (!ForWriteLocked) {
    // Arm the whole host page: only the parts in RWXIntervals are protected below.
    Address = DropBase;
    Size = DropEnd - DropBase;
  }
  const auto End = Address + Size;
  std::shared_lock Lock(IntervalsLock);

  if (SMCDetectionDisabled) {
    return false;
  }
"""),
        ("""          // NOTE: This assumes CodeInvalidationMutex is locked by the caller
          InvalidateIntervalInternalLocked(Address, Size);
""",
         """          // NOTE: This assumes CodeInvalidationMutex is locked by the caller
          InvalidateIntervalInternalLocked(DropBase, DropEnd - DropBase);
"""),
    ],
    MODULE: [
        (f"CTX->IsAddressInCurrentBlock(Thread, FaultAddress & {PAGE}MASK, {PAGE}SIZE)) {{",
         "CTX->IsAddressInCurrentBlock(Thread, FaultAddress & FEX::Windows::InvalidationTracker::TrapPageMask,\n"
         "                                       FEX::Windows::InvalidationTracker::TrapPageSize)) {"),
        ("    uint32_t HotThreshold = 0;\n",
         "    // smc-host-page-v1 crystall: upstream's threshold again, a 16 KB page takes more faults than a 4 KB one.\n"
         "    uint32_t HotThreshold = 64;\n"
         "    LogMan::Msg::IFmt(\"FEX: smc-host-page-v1 crystall trap page {:#x}\", FEX::Windows::InvalidationTracker::TrapPageSize);\n"),
    ],
}


def patched(name, source):
    # The header, the tracker and the module each carry the marker once patched.
    if MARK in source:
        return source
    for old, new in EDITS[name]:
        if source.count(old) != 1:
            raise ValueError(f"{name}: expected one place, found {source.count(old)}: {old.strip().splitlines()[0]}")
        source = source.replace(old, new, 1)
    return source


if __name__ == "__main__":
    root = Path(sys.argv[1])
    try:
        # Everything or nothing: half of it would arm pages nobody drops.
        results = {name: patched(name, (root / name).read_text(encoding="utf-8")) for name in EDITS}
    except ValueError as error:
        sys.exit(f"patch-fex-ios-smc-host-page: {error}")
    for name, text in results.items():
        (root / name).write_text(text, encoding="utf-8", newline="\n")
