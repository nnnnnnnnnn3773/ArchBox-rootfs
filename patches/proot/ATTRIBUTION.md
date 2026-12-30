# ATTRIBUTION — DroidDeck proot patch set (staged reference copy)

> Status: staged 2026-12-30 for FUTURE use in the ArchBox-rootfs repo.
> Nothing in this directory is our own work except `ATTRIBUTION.md` and
> `APPLY-NOTES.md`. All other files are verbatim copies of upstream
> DroidDeck files (see file list below); the upstream build script is
> saved as `build-droiddeck-proot.sh.txt` and is **not** claimed as ours.

## Source

- Project: **DroidDeck**
- Upstream repository: `https://gitlab.com/droiddeck/DroidDeck` (branch `main`)
- Path in repo: `tools/proot/`
- Tree listing used: GitLab API
  `https://gitlab.com/api/v4/projects/droiddeck%2FDroidDeck/repository/tree?path=tools%2Fproot&per_page=100&recursive=true`
  (via `webfetch`, HTTP 200; contains `patches/0001…0030` — 32 patch
  files, `0012` and `0015` each appearing twice — plus `build.sh`,
  `statx_mnt_id.h`, `profile.h`, `guest_dns_port.h`, `talloc-config.h`,
  `PATCHES.md`, `source.env`, and the unrelated `bench/` and `fastpath/`
  subtrees which were out of scope for this fetch)
- Raw file URLs: `https://gitlab.com/droiddeck/DroidDeck/-/raw/main/tools/proot/<path>`
- Fetch date: 2026-12-30

## Licence

- **GPL-3.0** (GNU General Public License version 3). Verified by fetching
  `LICENSE` at the repository root
  (`https://gitlab.com/droiddeck/DroidDeck/-/raw/main/LICENSE`, via
  `webfetch`, HTTP 200): the file is the GPLv3 text, and its "How to
  Apply" appendix names the program ("DroidDeck brings the SteamOS
  experience to Android", Copyright (C) 2026 DroidDeck contributors)
  under GPLv3-or-later. The staged patches are therefore distributed
  under GPL-3.0-or-later terms as part of that project; keep the patches,
  the patched proot source and our build script open under GPL-3.0 in
  the rootfs repo (see "Our usage plan"). The `LICENSE` file itself is
  cited here, not staged.

## Pinned upstream versions

Upstream `tools/proot/build.sh` does not inline the pins: it sources
`source.env` next to it (`. "$HERE/source.env"`). `source.env` is staged
verbatim below. Extracted values:

- Termux proot (`github.com/termux/proot`):
  - `PROOT_COMMIT=4dba3afbf3a63af89b4d9c1a59bf2bda10f4d10f`
    (upstream `PATCHES.md` shorthand: `4dba3afb`, "Termux's 5.1.107-70
    package, the proot the Linux runtime ships at
    `opt/android-host/proot`"; every `file.c:line` site in that binary
    matches this commit, per upstream)
  - `PROOT_SHA256=de94f648547d1b62431073b82dc99d56ef0ddcef6da022e0dfffe2bf661cc34e`
    (tarball `https://github.com/termux/proot/archive/${PROOT_COMMIT}.tar.gz`)
- Samba talloc:
  - `TALLOC_VERSION=2.4.3` (matches `talloc-config.h`:
    `TALLOC_BUILD_VERSION_MAJOR 2 / MINOR 4 / RELEASE 3`)
  - `TALLOC_SHA256=dc46c40b9f46bb34dd97fe41f548b0e8b247b77a918576733c528e83abd854dd`
    (tarball `https://www.samba.org/ftp/talloc/talloc-${TALLOC_VERSION}.tar.gz`,
    fallback `https://distfiles.macports.org/talloc/talloc-${TALLOC_VERSION}.tar.gz`)
  - talloc is linked statically (`libtalloc.a` from `talloc.c` compiled
    with the staged `talloc-config.h` as `config/config.h`), so the
    resulting `libproot.so` carries no talloc dependency.

`source.env` and `PATCHES.md` are staged verbatim as upstream reference
(`source.env` is required by upstream `build.sh`; `PATCHES.md` is
upstream's own per-patch summary used for APPLY-NOTES.md). Both are
upstream DroidDeck content, GPL-3.0.

## Files staged (byte-accurate copies; sizes in bytes)

Root of this directory mirrors upstream `tools/proot/`. `build.sh` is
saved under the reference name `build-droiddeck-proot.sh.txt` as requested.

| Staged path | Upstream path | Bytes |
|---|---|---:|
| `build-droiddeck-proot.sh.txt` | `tools/proot/build.sh` | 3979 |
| `statx_mnt_id.h` | `tools/proot/statx_mnt_id.h` | 2920 |
| `profile.h` | `tools/proot/profile.h` | 3379 |
| `guest_dns_port.h` | `tools/proot/guest_dns_port.h` | 4905 |
| `talloc-config.h` | `tools/proot/talloc-config.h` | 918 |
| `source.env` | `tools/proot/source.env` | 232 |
| `PATCHES.md` | `tools/proot/PATCHES.md` | 17735 |

Patches (`patches/`, 32 files: 0001–0030, with 0012 and 0015 duplicated):

| Staged path | Bytes |
|---|---:|
| `patches/0001-tracee-lookup-by-pid.patch` | 4116 |
| `patches/0002-canon-resolve-parent-at-once.patch` | 6768 |
| `patches/0003-clone3-flags-read-guard.patch` | 1295 |
| `patches/0004-seccomp-filter-by-argument.patch` | 7383 |
| `patches/0005-seccomp-skip-unneeded-sysexit.patch` | 7494 |
| `patches/0006-clone3-exit-signal.patch` | 1177 |
| `patches/0007-proc-self-thread-group.patch` | 2501 |
| `patches/0008-fchmodat2-openat2.patch` | 3616 |
| `patches/0009-tracee-relatives-sweep.patch` | 2619 |
| `patches/0010-new-mount-api-enosys.patch` | 2930 |
| `patches/0011-kompat-utsname-only.patch` | 1847 |
| `patches/0012-android-hardlink-denial.patch` | 2560 |
| `patches/0012-fake_id0-identity-only.patch` | 2814 |
| `patches/0013-seccomp-ioctl-by-request-and-kernel-exit-stops.patch` | 4729 |
| `patches/0014-fastpath-trampoline.patch` | 6113 |
| `patches/0015-lost-fork-events.patch` | 8956 |
| `patches/0015-statx-mnt-id-fdinfo.patch` | 1314 |
| `patches/0016-robust-list-from-seccomp.patch` | 2127 |
| `patches/0017-android-execstack-denial.patch` | 2826 |
| `patches/0018-syscall-handler-profile.patch` | 1032 |
| `patches/0019-openat2-emulation.patch` | 2125 |
| `patches/0020-l2s-visible-exe.patch` | 3206 |
| `patches/0021-fake-root-real-fifo-errors.patch` | 995 |
| `patches/0022-fake-root-statx-owners.patch` | 736 |
| `patches/0023-reused-pid-new-child.patch` | 1579 |
| `patches/0024-execveat-absolute-path.patch` | 1643 |
| `patches/0025-fastpath-trampoline-sigsys-enosys.patch` | 1601 |
| `patches/0026-arm64-kernel-program-layout.patch` | 576 |
| `patches/0027-guest-seccomp-sigsys.patch` | 1942 |
| `patches/0028-fchdir-open-directory.patch` | 2840 |
| `patches/0029-proc-pid-root-guest.patch` | 283 |
| `patches/0030-guest-dns-port.patch` | 8606 |

Not staged (out of the requested fetch list): upstream `tools/proot/bench/`
and `tools/proot/fastpath/` subdirectories. See APPLY-NOTES.md caveats
about `PROOT_FASTPATH`.

## Fetch failures and how the files were obtained

GitLab rate-limited burst raw downloads with **HTTP 429** during this
fetch. No file content was fabricated; failures and the fallback are
recorded here as requested.

- `webfetch` (text) succeeded (HTTP 200) for: the API tree listing,
  `tools/proot/build.sh`, `tools/proot/statx_mnt_id.h`,
  `tools/proot/profile.h`, `tools/proot/guest_dns_port.h`,
  `tools/proot/talloc-config.h`, `tools/proot/PATCHES.md`,
  `tools/proot/source.env`, and repo-root `LICENSE`.
- `webfetch` failed with **HTTP 429** for these raw patch URLs
  (parallel batch 0001–0008, plus single retries of 0001 and 0008,
  also 429):
  `https://gitlab.com/droiddeck/DroidDeck/-/raw/main/tools/proot/patches/0001-tracee-lookup-by-pid.patch`,
  `…/0002-canon-resolve-parent-at-once.patch`,
  `…/0003-clone3-flags-read-guard.patch`,
  `…/0004-seccomp-filter-by-argument.patch`,
  `…/0005-seccomp-skip-unneeded-sysexit.patch`,
  `…/0006-clone3-exit-signal.patch`,
  `…/0007-proc-self-thread-group.patch`,
  `…/0008-fchmodat2-openat2.patch` — all under
  `https://gitlab.com/droiddeck/DroidDeck/-/raw/main/tools/proot/patches/`.
- Direct sequential `curl` of the same raw URLs then succeeded for
  `statx_mnt_id.h`, `profile.h`, `guest_dns_port.h`, `talloc-config.h`,
  `PATCHES.md`, `source.env` and patches `0001`–`0007` (HTTP 200), after
  which GitLab again returned **HTTP 429** (`curl` exit 22) for patches
  `0008`–`0030` and for `build.sh` at the same raw-URL pattern above.
- Fallback after an idle backoff: one request for the repo archive
  `https://gitlab.com/droiddeck/DroidDeck/-/archive/main/DroidDeck-main.tar.gz`
  returned **HTTP 200, 303752333 bytes**. Only the
  `tools/proot/{patches/,build.sh,statx_mnt_id.h,profile.h,guest_dns_port.h,talloc-config.h,PATCHES.md,source.env}`
  subset was extracted from it.
- Verification that the archive fallback is byte-identical to the raw
  downloads: SHA-256 of the archive-extracted `statx_mnt_id.h`,
  `profile.h`, `guest_dns_port.h`, `talloc-config.h`, `PATCHES.md`,
  `source.env` and patches `0001`–`0007` all match the staged
  raw-downloaded copies exactly. Patches `0008`–`0030` and `build.sh`
  in this directory are the archive copies from that same verified
  `main` snapshot (sizes in the table above; `build.sh` = 3979 bytes,
  matching the size reported for the raw URL).

## Our usage plan (future, ArchBox-rootfs repo)

- Apply these patches onto the **same pinned Termux proot commit**
  (`PROOT_COMMIT` above) in the ArchBox-rootfs repo CI, reproducing
  upstream's sequence: verify tarball SHA-256 → copy `statx_mnt_id.h`,
  `profile.h`, `guest_dns_port.h` into the proot tree → `patch -p1
  --forward` for every `patches/*.patch` in glob order → build static
  talloc 2.4.3 with `talloc-config.h` → build proot/loader → run the
  `HAVE_SECCOMP_FILTER` / `HAVE_PROCESS_VM` grep checks (see
  APPLY-NOTES.md). This staging directory is reference material only;
  nothing here is built or shipped from here.
- **GPL compliance: source open.** DroidDeck is GPL-3.0 and Termux proot
  is GPL-2.0-or-later; the patched proot we ship must keep its
  corresponding source available under GPL-3.0 — i.e. the rootfs repo
  must carry these patches, the pins (`source.env` values), and our CI
  build script that reproduces `libproot.so` / `libproot-loader.so`,
  with licence notices intact. Do not ship the binaries without the
  source.
