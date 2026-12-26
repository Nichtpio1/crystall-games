#!/usr/bin/env python3
"""Self-modifying code on 16 KB host pages: the tracker's own functions against a small model.

Takes the functions out of FEX's InvalidationTracker.cpp, once as pinned and once with
tools/patch-fex-ios-smc-host-page.py, and compiles them on the host with stub types. The
model gives a host page the union of its four guest pages' protections, as Wine does, and
runs random translations and stores. A translation whose page was rewritten without the
tracker hearing of it is the bug: the pinned code must show it, the patched code must not.
"""
from pathlib import Path
import importlib.util
import os
import re
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
fex = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "FEX"
spec = importlib.util.spec_from_file_location("hostpage", root / "tools/patch-fex-ios-smc-host-page.py")
overlay = importlib.util.module_from_spec(spec)
spec.loader.exec_module(overlay)

NAMES = ["HandleRWXAccessViolation", "ReprotectRWXIntervals", "BeginUntrackedWriteLocked", "EnableHotSMCPages", "IsHotSMCPage",
         "CountSMCWriteFault", "ForgetHotSMCPages", "GetTrapProt", "GetUntrapProt", "ProtectRWXIntervalsInternal"]


def functions(source):
    out = []
    for name in NAMES:
        start = re.search(rf"^\S[^\n;]*InvalidationTracker::{name}\(", source, re.M)
        assert start, name
        out.append(source[start.start():source.index("\n}\n", start.start()) + 3])
    text = "\n".join(out)
    # The clock: the model's own, one tick a step.
    text = re.sub(r'__asm volatile\("mrs %0, cntvct_el0"[^;]*;', "Now = Clock;", text)
    return re.sub(r'__asm volatile\("mrs %0, cntfrq_el0"[^;]*;', "Frequency = 1000;", text)


HARNESS = r"""
#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <shared_mutex>
#include <utility>
using ULONG = unsigned; using SIZE_T = size_t;
constexpr ULONG PAGE_READONLY = 2, PAGE_READWRITE = 4, PAGE_EXECUTE_READ = 0x20, PAGE_EXECUTE_READWRITE = 0x40;
static uint64_t Clock;
constexpr uint64_t Base = 0x7177bc8000, Pages = 40, RwxPages = 38;   // the last host page is shared with other memory
static bool W[Pages];                                                // the guest pages' own write bits
static void* NtCurrentProcess() { return nullptr; }
static void NtProtectVirtualMemory(void*, void** A, SIZE_T* S, ULONG P, ULONG* Old) {
  uint64_t B = reinterpret_cast<uint64_t>(*A), E = B + *S;
  for (uint64_t p = (B - Base) >> 12; p < (E - Base + 0xfff) >> 12; p++) {
    if (p >= RwxPages) { printf("protected memory that is not the program's code\n"); exit(2); }
    W[p] = P == PAGE_EXECUTE_READWRITE || P == PAGE_READWRITE;
  }
  *Old = 0;
}
namespace LogMan::Msg { template<typename... T> void EFmt(T&&...) {} }
namespace FEXCore::Core { struct InternalThreadState {}; }
namespace FEXCore::Utils { constexpr uint64_t FEX_PAGE_SIZE = 4096, FEX_PAGE_SHIFT = 12, FEX_PAGE_MASK = ~0xfffULL; }
struct Intervals {
  struct Result { bool Enclosed; uint64_t Size; };
  Result Query(uint64_t A) const {
    const uint64_t E = Base + RwxPages * 4096;
    if (A < Base) return {false, Base - A};
    return A < E ? Result {true, E - A} : Result {false, 0};
  }
};
struct None { Intervals::Result Query(uint64_t) const { return {false, 0}; } };
struct Context { std::recursive_mutex M; std::recursive_mutex& GetCodeInvalidationMutex() { return M; } };
static uint64_t Bytes[Pages], Translated[Pages];                     // version of a page, version it was translated at (0: not)
static bool SelfChecking[Pages];
class InvalidationTracker {
public:
#ifdef PATCHED
  static constexpr uint64_t TrapPageSize = 0x4000, TrapPageMask = ~(TrapPageSize - 1);
#endif
  bool HandleRWXAccessViolation(FEXCore::Core::InternalThreadState*, uint64_t, uint64_t, bool* = nullptr);
  void ReprotectRWXIntervals(uint64_t, uint64_t);
  bool BeginUntrackedWriteLocked(uint64_t, uint64_t);
  void EnableHotSMCPages(uint32_t);
  bool IsHotSMCPage(uint64_t) const;
  bool CountSMCWriteFault(uint64_t);
  void ForgetHotSMCPages(uint64_t, uint64_t);
  ULONG GetTrapProt(uint64_t) const;
  ULONG GetUntrapProt(uint64_t) const;
  bool ProtectRWXIntervalsInternal(uint64_t, uint64_t, bool);
  void DetectMonoBackpatcherBlock(FEXCore::Core::InternalThreadState*, uint64_t) {}
  void InvalidateIntervalInternalLocked(uint64_t A, uint64_t S) {
    for (uint64_t p = 0; p < Pages; p++) if (Base + p * 4096 < A + S && Base + p * 4096 + 4096 > A) Translated[p] = 0;
  }
  Intervals RWXIntervals; None DEPPromotedIntervals; Context CTX;
  mutable std::shared_mutex IntervalsLock;
  bool SMCDetectionDisabled {}, DEPDisabled {};
  static constexpr size_t HotFaultSlots = 64, MaxHotPages = 64;
  struct HotFaultSlot { uint64_t Page, WindowStart; uint32_t Count; };
  uint32_t HotPageThreshold {}; std::mutex HotPagesLock; HotFaultSlot HotFaults[HotFaultSlots] {};
  std::atomic<uint64_t> HotPages[MaxHotPages] {}; std::atomic<uint32_t> HotPagesUsed {};
};
@FUNCTIONS@
int main(int argc, char** argv) {
  static InvalidationTracker T;
  T.EnableHotSMCPages(atoi(argv[1]));
  srand(7);
  for (uint64_t p = 0; p < RwxPages; p++) W[p] = true, Bytes[p] = 1;
  unsigned Stale = 0, Faults = 0, Hot = 0;
  for (Clock = 1; Clock < 200000; Clock++) {
    // Mostly the same few pages, as a protector's loop does.
    const uint64_t p = rand() % 4 ? rand() % 8 : rand() % (RwxPages - 2), A = Base + p * 4096;
    const int What = rand() % 16;
    if (What < 7) {                                                  // run it: translate if there is no translation
      if (!Translated[p]) { Translated[p] = Bytes[p]; SelfChecking[p] = T.IsHotSMCPage(A); T.ReprotectRWXIntervals(A, 4096); }
      if (Translated[p] != Bytes[p]) { if (SelfChecking[p]) { Translated[p] = Bytes[p]; Hot++; } else Stale++, Translated[p] = Bytes[p]; }
    } else if (What < 15) {                                          // a store by the program
      const uint64_t H = p & ~3ULL;
      if (!(W[H] || W[H + 1] || W[H + 2] || W[H + 3])) {
        Faults++;
        if (!T.HandleRWXAccessViolation(nullptr, 0, A + rand() % 4096)) { printf("a store was refused\n"); return 2; }
        if (!(W[H] || W[H + 1] || W[H + 2] || W[H + 3])) { printf("the store would fault for ever\n"); return 2; }
      }
      Bytes[p]++;
    } else {                                                         // a store the emulator is told about beforehand
      std::scoped_lock L(T.CTX.M);
      T.BeginUntrackedWriteLocked(A, 4096);
      Bytes[p]++;
    }
  }
  printf("stale translations run: %u (write faults %u, self-checking hits %u)\n", Stale, Faults, Hot);
  return Stale ? 1 : 0;
}
"""


def run(source, threshold, define):
    with tempfile.TemporaryDirectory() as tmp:
        file, exe = Path(tmp) / "t.cpp", Path(tmp) / "t"
        file.write_text(HARNESS.replace("@FUNCTIONS@", functions(source)))
        subprocess.run([os.environ.get("CXX", "clang++"), "-std=c++20", "-O1", *define, str(file), "-o", str(exe)], check=True)
        done = subprocess.run([str(exe), str(threshold)], capture_output=True, text=True)
        print(f"{'patched' if define else 'pinned'}, hot pages {threshold}: {done.stdout.strip()}")
        return done.returncode


sources = {name: (fex / name).read_text(encoding="utf-8") for name in overlay.EDITS}
patched = {name: overlay.patched(name, text) for name, text in sources.items()}
assert all(overlay.patched(name, text) == text for name, text in patched.items()), "not idempotent"
if patched != sources:
    assert run(sources[overlay.TRACKER], 0, []) == 1, "the model no longer shows the bug in the pinned code"
assert run(patched[overlay.TRACKER], 0, ["-DPATCHED"]) == 0
assert run(patched[overlay.TRACKER], 64, ["-DPATCHED"]) == 0
print("ok")
