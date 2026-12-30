# Building & running the M3 guest tests

Sources only in this directory (`guest-tests/*.c`) — **no compiled
binaries are committed**. Build outputs go to a scratch dir outside
the repo. The tests are guest-glibc aarch64 programs: they must be
cross-compiled against the *extracted guest rootfs as sysroot* with
the NDK clang, exactly the pattern already used for the probe shim
(`archbox-probe-shim.so`), and they can only run inside the guest
runtime (LoaderProbeManual / in-app terminal) — never via
`adb shell` directly, because the host kernel would resolve their
PT_INTERP (`/lib/ld-linux-aarch64.so.1`) on the host fs and fail
with ENOENT (see `modules/m1-device-test/guest-smoke.sh` header).

## 1. Cross-compile (Windows host, PowerShell)

Prerequisites: Android NDK clang and an extracted guest rootfs
directory containing `lib/ld-linux-aarch64.so.1`, `usr/include/`,
`usr/lib/` (the same rootfs copy used as sysroot for the probe shim).

```powershell
# --- fill these in for your machine ---
$Clang  = "D:\sdk\android-ndk-r27\toolchains\llvm\prebuilt\windows-x86_64\bin\clang.exe"
$Rootfs = "C:\path\to\extracted-rootfs"          # guest rootfs, used as sysroot
$Src    = "E:\linux arm\modules\m3-threads\guest-tests"
$Out    = "C:\Temp\opencode\m3-guest-tests"      # scratch, never committed
New-Item -ItemType Directory -Force $Out | Out-Null

& $Clang --target=aarch64-linux-gnu --sysroot=$Rootfs `
    -std=c11 -O2 -Wall -Wextra -pthread `
    -o "$Out\thread_test" "$Src\thread_test.c"

& $Clang --target=aarch64-linux-gnu --sysroot=$Rootfs `
    -std=c11 -O2 -Wall -Wextra `
    -o "$Out\fork_exec_test" "$Src\fork_exec_test.c"

& $Clang --target=aarch64-linux-gnu --sysroot=$Rootfs `
    -std=c11 -O2 -Wall -Wextra `
    -o "$Out\mmap_test" "$Src\mmap_test.c"
```

Notes:

- Dynamic linking against the guest glibc is intended (default);
  do **not** add `-static` — these tests must exercise the guest
  loader/ld-linux path, and `-pthread` is harmless on glibc ≥ 2.34
  (where pthread lives in libc) and required on older layouts.
- Sanity-check one output before pushing:
  `& <ndk>\toolchains\llvm\prebuilt\windows-x86_64\bin\llvm-readelf.exe -h $Out\thread_test`
  → `Machine: AArch64`; `llvm-readelf.exe -l` → INTERP points at the
  guest `ld-linux-aarch64.so.1`.
- If clang can't find `crt1.o`/headers, the sysroot path is wrong:
  `--sysroot` must point at the rootfs *root* (the dir containing
  `usr/include/stdio.h`), not at the NDK sysroot and not at a
  subdir of the rootfs. (Git-Bash users: same flags, drop the
  PowerShell backticks/`&`.)

## 2. Push into the device rootfs

Destination inside the guest: `/usr/local/bin/archbox-tests/`.
On the device that is `<files>/archroot/gen-<N>/usr/local/bin/archbox-tests/`
where `<N>` comes from the `archroot/current` marker file. The app
is debuggable in the builds that ship the probe, so `run-as` works:

```bash
PKG=com.archbox.app
GEN=$(adb shell run-as $PKG cat files/archroot/current)   # marker FILE, trim whitespace/newline
adb push /c/Temp/opencode/m3-guest-tests/thread_test    /data/local/tmp/thread_test
adb push /c/Temp/opencode/m3-guest-tests/fork_exec_test /data/local/tmp/fork_exec_test
adb push /c/Temp/opencode/m3-guest-tests/mmap_test      /data/local/tmp/mmap_test
adb shell run-as $PKG sh -c "
  D=files/archroot/gen-$GEN/usr/local/bin/archbox-tests
  mkdir -p \$D
  cp /data/local/tmp/thread_test    \$D/thread_test
  cp /data/local/tmp/fork_exec_test \$D/fork_exec_test
  cp /data/local/tmp/mmap_test      \$D/mmap_test
  chmod 755 \$D/thread_test \$D/fork_exec_test \$D/mmap_test
  ls -l \$D"
```

(Adjust `$GEN` handling to your shell — the marker file contains
just the generation number; strip any trailing CR/LF before use.)

## 3. Run via LoaderProbeManual

Run each binary as a guest command through the manual-map probe —
i.e. via a guest `bash -c` handed to LoaderProbeManual (through
whatever intent-extra / debug-file / hardcoded command channel the
main session's LoaderProbeManual exposes), for example:

```
/usr/local/bin/archbox-tests/thread_test; echo rc=$?
/usr/local/bin/archbox-tests/fork_exec_test; echo rc=$?
/usr/local/bin/archbox-tests/mmap_test; echo rc=$?
```

Or equivalently in the in-app guest terminal. Capture evidence from
logcat (`adb logcat -d -s ARCHBOX_PROBE:V`) and/or the probe result
file under `run-as … files/debugprobe/` (same channels as
`LoaderProbeActivity`), including any probe-shim `TRAP nr=…` lines
on guest stderr — those lines are the diagnostic for §2/§5 of
`ANALYSIS.md` (435 = clone3, 293 = rseq, 221 = execve).

### Expected results

| Test | Guest stdout | Exit | If it fails, look for |
|---|---|---|---|
| `thread_test` | `THREADS_OK sum=1400` | 0 | `THREADS_FAIL pthread_create rc=…` (clone3 answered non-ENOSYS, or clone broken), or *silent death* = platform seccomp killed clone3/rseq before our handler ran |
| `fork_exec_test` | `hello-from-child` then `FORKEXEC_OK` | 0 | `FORKEXEC_FAIL child execl errno=2`, child status 127, no echo line = guest `execve` re-entry not yet implemented (expected limitation signature, see ANALYSIS.md §8) |
| `mmap_test` | `MMAP_OK` | 0 | `MMAP_FAIL stage=… errno=…` names the exact failing call (`mmap-anon`, `mmap-shared`, `pread-after-mmap-write`, …) |

Healthy-path trap evidence: `TRAP nr=435` (clone3 → glibc falls
back to clone) and, once rseq (293) is added to the handler's
ENOSYS list, `TRAP nr=293` with the process surviving. Absence of a
TRAP line *plus* sudden death points at the platform filter, not
at the loader — record the device/API level when reporting that.
