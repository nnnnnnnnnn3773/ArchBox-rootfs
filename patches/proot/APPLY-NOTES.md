# APPLY-NOTES — DroidDeck proot patch set (staging reference)

Source: DroidDeck `tools/proot/` (`gitlab.com/droiddeck/DroidDeck`, branch `main`
at fetch time). See `ATTRIBUTION.md` for provenance, licence, pins and the file
list with sizes. This file is our own summary for future use in the
ArchBox-rootfs repo CI; it is not upstream text (upstream's own summary is
their `tools/proot/PATCHES.md`, fetched for reference but not part of the
required staged set).

Staging layout (mirrors upstream `tools/proot/`):

```
modules/m3-proot-patches/
  patches/*.patch          32 patch files, 0001–0030 (0012 and 0015 each appear twice)
  statx_mnt_id.h           -> copied to <proot>/src/tracee/statx_mnt_id.h
  profile.h                -> copied to <proot>/src/syscall/profile.h
  guest_dns_port.h         -> copied to <proot>/src/syscall/guest_dns_port.h
  talloc-config.h          -> copied to <talloc>/config/config.h
  build-droiddeck-proot.sh.txt   upstream tools/proot/build.sh, kept as .txt reference only
  ATTRIBUTION.md, APPLY-NOTES.md (ours)
```

## How the patches apply (upstream build.sh, verbatim logic)

Upstream `build.sh` (saved here as `build-droiddeck-proot.sh.txt` — reference
only, **not ours**) does, in order:

1. Sources `source.env` next to it for the pins (see ATTRIBUTION.md):
   `PROOT_COMMIT`, `PROOT_SHA256`, `TALLOC_VERSION`, `TALLOC_SHA256`.
2. Fetches `https://github.com/termux/proot/archive/${PROOT_COMMIT}.tar.gz`
   and Samba talloc `${TALLOC_VERSION}` tarball, verifying SHA-256 each time.
3. Copies the three companion headers into the extracted proot tree
   **before** patching:
   - `statx_mnt_id.h` → `src/tracee/statx_mnt_id.h`
   - `profile.h` → `src/syscall/profile.h`
   - `guest_dns_port.h` → `src/syscall/guest_dns_port.h`
4. Applies every patch in shell-glob order — this order matters (two numbers
   are duplicated: `0012-android-hardlink-denial` before
   `0012-fake_id0-identity-only`, and `0015-lost-fork-events` before
   `0015-statx-mnt-id-fdinfo`, lexical by full filename):

   ```sh
   for patch in "$HERE"/patches/*.patch; do
     patch -d "$WORK/proot" -p1 --forward --quiet < "$patch"
   done
   ```

   i.e. `patch -p1` against the extracted Termux proot tree root, `--forward`
   (already-applied patches are skipped, not reversed), quiet. The patches
   only apply cleanly against the pinned commit — future CI must pin the
   same `PROOT_COMMIT` first and only rebase deliberately.
5. Copies `talloc-config.h` to `talloc/config/config.h`, compiles talloc
   statically with the NDK clang (`-DHAVE_CONFIG_H`), archives `libtalloc.a`.
6. Builds proot + loader with the Android NDK
   (`aarch64-linux-android${API}-clang`, `API=26` in upstream),
   `CPPFLAGS="-D_FILE_OFFSET_BITS=64 -D_GNU_SOURCE -I. -I<work>/talloc
   -DARG_MAX=131072 -Wno-error=implicit-function-declaration"`,
   `LDFLAGS="<work>/libtalloc.a -Wl,-z,noexecstack"`,
   `PROOT_UNBUNDLE_LOADER=/nonexistent`, target `proot loader`
   (gawk/`strtonum` required for `loader-info.awk`), then strips and installs
   `libproot.so` and `libproot-loader.so`.
7. Verifies the build (see below) before accepting the outputs.

For ArchBox-rootfs CI the same sequence should be reproduced (our own CI
script, not a copy of theirs): pin → SHA-256 check → copy 3 headers →
`patch -p1 --forward` in glob order → static talloc with our
`talloc-config.h` → build → grep/NEEDED verification.

## Verification checks copied from upstream build.sh

These are the exact greps upstream runs after building; a build without
them is rejected (`exit 1`):

```sh
grep -q '^#define HAVE_SECCOMP_FILTER' "$WORK/proot/src/build.h" \
  || { echo "ERROR: proot was built without seccomp acceleration"; exit 1; }
grep -q '^#define HAVE_PROCESS_VM' "$WORK/proot/src/build.h" \
  || { echo "ERROR: proot was built without process_vm"; exit 1; }
```

Plus (also upstream): every `NEEDED` entry of `libproot.so` (via
`llvm-readelf -d`) must be one of `libc.so|libdl.so|libm.so`, otherwise the
build fails. And `ls -l` of the two outputs is printed.

Note the greps are anchored to the start of the line (`^#define ...`) in
`src/build.h` — not to the patch files. Reproduce them as-is in CI.

## Performance vs Android-specific vs correctness

Classification below follows upstream `PATCHES.md` groupings. Many patches
are both: on Android the seccomp/ptrace-stop cost is the performance problem
(every traced syscall is a tracer round-trip), and several exist because
Android's app SELinux/seccomp policy denies syscalls a desktop kernel allows.

### Performance (fewer ptrace stops / faster path resolution)

- `0001-tracee-lookup-by-pid` — tracees hashed by pid; no list walk per stop.
- `0002-canon-resolve-parent-at-once` — `O_PATH` open of parent once for clean
  deep guest paths under the rootfs binding, instead of `lstat` per component.
  **f2fs note:** upstream states this fast path "stays off while the f2fs
  workaround is active" (and extensions still see the parent's host path).
  Verified in the patch itself: 0002 also touches upstream Termux proot's
  `src/path/f2fs-bug.c/.h`, refactoring `should_skip_file_access_due_to_f2fs_bug()`
  to expose a one-shot-probed predicate `f2fs_bug_workaround_active(tracee)`
  (`f2fs_bug_probed`/`f2fs_bug_detected` statics), and gates the new canon
  shortcut with `if (tracee->glue_type != 0 || f2fs_bug_workaround_active(tracee))`
  (fall back to the old walk). So the f2fs workaround/detection lives in
  upstream proot; 0002 makes the shortcut respect it. Do not "optimise" by
  removing that gate without understanding the f2fs bug it works around.
- `0004-seccomp-filter-by-argument` — trace `prctl` only for `PR_SET_DUMPABLE`,
  `setrlimit`/`prlimit64` only for `RLIMIT_STACK`, `uname` only on x86_64.
- `0005-seccomp-skip-unneeded-sysexit` — one register fetch per seccomp stop;
  skip exit stops for `wait4`/`waitpid` and for `accept`/`accept4` without
  sockaddr (unless an extension replaced the syscall).
- `0009-tracee-relatives-sweep` — child counts avoid full tracee walks;
  per-stop memory collector emptied, not freed/reallocated.
- `0011-kompat-utsname-only` (DroidDeck) — kompat otherwise traps futex,
  fcntl, epoll_pwait, pselect6, pipe2, eventfd2, socket… and strips vDSO;
  when no utsname/hwcap rewrite is needed it traces only
  `uname`/`sethostname`/`setdomainname`. Upstream measured e.g. futex
  ping-pong 467→97 µs and `epoll_pwait` 60→0.8 µs on SD 8 Gen 2.
- `0012-fake_id0-identity-only` (DroidDeck) — when `-i uid:gid` matches the
  real ids (and is not 0), fake_id0 traces only the `set*id` family and xattr
  fixups instead of every `fstat`/`stat`/`sendmsg`/`socket`/… .
- `0013-seccomp-ioctl-by-request-and-kernel-exit-stops` (DroidDeck) — trace
  only the ioctl requests enter/exit.c act on (termios2/`TCSETSF`/`FICLONE`),
  emitted first in the filter; drops `faccessat2` and `statx` exit stops on
  kernels ≥ 5.8 (see 0015-statx / 0022 for the cases that still need them).
- `0028-fchdir-open-directory` — `fchdir` via `/proc/<pid>/fd/<n>` + one
  `stat`, with round-trip checks, instead of a per-component `lstat` walk
  (upstream: ~4 ms → <0.1 ms per call behind Android's FUSE daemon).
- Prototype, inert unless `PROOT_FASTPATH` is set: `0014-fastpath-trampoline`,
  `0025-fastpath-trampoline-sigsys-enosys`, and the fast-path parts of
  `0027-guest-seccomp-sigsys`. Verified from the patch headers: 0014 touches
  only `src/syscall/enter.c`, `src/syscall/seccomp.c`, `src/tracee/event.c`
  (0025: `seccomp.c/.h`, `src/tracee/seccomp.c`; 0027: `src/tracee/seccomp.h/.c`,
  `event.c`) — they teach proot to recognise a trampoline page
  (`FASTPATH_STUB_ADDR 0xffff00000`, upstream `tools/proot/fastpath/`) but do
  **not** add the stub/fastpath source itself, and upstream `build.sh` does
  not copy `fastpath/` into the proot tree. Upstream's `fastpath/` and
  `bench/` sources are **not** in this staged set (per the fetch list);
  fetch them before enabling `PROOT_FASTPATH` in CI.

### Android-specific (app sandbox / SELinux / seccomp policy / old kernels)

- `0010-new-mount-api-enosys` (Flatpak) — `open_tree`/`move_mount`/`fspick`/
  `mount_setattr` answer `ENOSYS` so libglnx falls back to `openat` instead
  of leaking the host root fd.
- `0012-android-hardlink-denial` — Android SELinux denies hard links
  (`linkat` → `EACCES`) and `O_TMPFILE` → `EOPNOTSUPP`; map to `EPERM` so
  ostree copies instead (Flatpak repo creation).
- `0017-android-execstack-denial` — Android denies the `mprotect(...|
  PROT_GROWSDOWN)` ld.so uses for `PT_GNU_STACK` objects (`EACCES`); trace
  only that exact request and answer success (stack stays non-exec).
- `0016-robust-list-from-seccomp` — Android refuses `set_robust_list`/
  `get_robust_list`; proot keeps/answers the head itself (SteamVR aborted
  on "futex robust_list not initialized by pthreads" otherwise).
- `0025-fastpath-trampoline-sigsys-enosys` — Android 10- refuses `statx`
  with `SIGSYS`; trampoline `statx` gets `ENOSYS` without a second
  (guest→host) translation that doubled the rootfs prefix.
- `0026-arm64-kernel-program-layout` — 39-bit (512 GiB) Android address
  space: loader/PIE/interpreter placement following `ELF_ET_DYN_BASE`,
  leaving the large contiguous range native kernels leave free.
- `0027-guest-seccomp-sigsys` — tell Android's policy trap
  (`SECCOMP_RET_DATA` 0) apart from the guest's own tagged seccomp traps
  (Firefox/Chromium sandboxes) and deliver the latter to the guest handler.
- `0015-statx-mnt-id-fdinfo` (old kernels) — on 4.11–5.7 fill a missing
  `STATX_MNT_ID` for `AT_EMPTY_PATH` from the pinned fd's fdinfo
  (companion `statx_mnt_id.h`); does not synthesize `STATX_MNT_ID_UNIQUE`.
- `0015-lost-fork-events` (old kernels) — Xiaomi msm 4.14 sometimes reports
  a new child with id 0; recover via `/proc` search / the creating thread's
  `clone` return. Completely missing notifications are not recovered.
- `0030-guest-dns-port` (companion `guest_dns_port.h`) — musl-static guests
  read `/etc/resolv.conf` and send to `127.0.0.1:53`, which an app cannot
  listen on; with `PROOT_DNS_PORT` set, redirect loopback port-53 traffic
  to the app's DNS port and rewrite replies back. No extra tracing when unset.
- `0029-proc-pid-root-guest` — `/proc/<pid>/root` of a tracee reads as `/`
  (guest path), not the rootfs host path (xdg-desktop-portal / Sunshine).

### Correctness / compat (guest-visible semantics, not mainly speed)

- `0003-clone3-flags-read-guard`, `0006-clone3-exit-signal` — clone3 flags /
  exit signal read as 64-bit `struct clone_args` fields; keep inherited flags
  when the struct cannot be read.
- `0007-proc-self-thread-group` — `/proc/self` = thread group;
  `/proc/thread-self` → `/proc/<tgid>/task/<tid>`.
- `0008-fchmodat2-openat2` — translate `fchmodat2` (honour
  `AT_SYMLINK_NOFOLLOW`); reject out-of-range syscall numbers. Its `openat2`
  answer is superseded by `0019-openat2-emulation` (plain `openat2` runs as
  translated `openat`; any `resolve` flag → `ENOSYS`).
- `0019-openat2-emulation`, `0020-l2s-visible-exe`, `0021-fake-root-real-fifo-errors`,
  `0022-fake-root-statx-owners` (needed because 0013 drops the `statx` exit
  stop — fake root must still rewrite statx owners when fake_id0 fakes ids),
  `0023-reused-pid-new-child` (non-leader `execve` + pid wrap at 32768 —
  retire the stale tracee entry instead of asserting), `0024-execveat-absolute-path`
  (absolute path ignores the fd, `execveat(fd, "/proc/self/exe")` from FEX).

### Diagnostics

- `0018-syscall-handler-profile` (companion `profile.h`) — `PROOT_PROFILE=1`
  per-syscall enter/exit counts and wall/CPU times as JSON on stderr;
  adds no ptrace stops.

## Caveats for our CI

- Pin first, patch second: the set is written against Termux proot
  `4dba3afbf3a63af89b4d9c1a59bf2bda10f4d10f` (see ATTRIBUTION.md). Any bump
  needs a deliberate rebase + the upstream equivalence/bench checks where
  available (their `bench/` suite is not staged here).
- Duplicate numbers (0012×2, 0015×2) are intentional upstream; apply all 32
  files in glob order, never deduplicate by number.
- `fastpath/` and `bench/` upstream subdirs were out of scope for this
  fetch; `PROOT_FASTPATH` work will need them (or confirmation the patches
  are self-contained) before enabling.
- GPL-3.0: see ATTRIBUTION.md. Keep the patched proot source open in the
  rootfs repo (patches + build script + pins), do not ship the binaries
  alone.
