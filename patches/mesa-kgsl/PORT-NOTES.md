# Port notes: DroidDeck Mesa KGSL patch set → Arch Linux ARM (ALARM) `mesa`

Staging module `m3-mesa-kgsl`. Patches are **staged copies only** — nothing here is wired into
any build yet. Base recipe assessed: ALARM `extra/mesa/PKGBUILD`
(`archlinuxarm/PKGBUILDs`, `master` at fetch time: `pkgver=26.3.3`, `epoch=1`, `pkgrel=1`;
the deployed aarch64 package on archlinuxarm.org was `1:26.3.1-2`, built 2026-11-20).

## Source pin

| Item | Value |
|---|---|
| Upstream repo | `https://gitlab.com/droiddeck/DroidDeck` (GitLab project id `90847798`) |
| Ref fetched | `main` |
| Commit | `0170d0bc015dde9e023f8a4a072c5d4dfe8bba82` (2026-12-30T17:52:04Z, "Merge branch 'fix/android17-bottom-screen' into 'main'") |
| Tree | `tools/ubuntu/patches/mesa/` recursive — **8 patches** (numbers 0002 and 0005 are absent upstream, see below) |
| License | GPL-3.0 (repo `LICENSE`) — see `ATTRIBUTION.md` |
| Fetch date | 2026-12-30 |

Downloads are byte-accurate: every file's git blob SHA-1 (computed locally over the
downloaded bytes) equals the blob ID in the GitLab tree at the pinned commit. Table in
`ATTRIBUTION.md`. (GitLab's HTTP API rate-limited this host with 429 mid-download, so the
last four patches were recovered from a `--filter=blob:none` clone at the same commit and
verified against the same blob IDs.)

## How DroidDeck builds it (their pattern, `tools/ubuntu/build-debs.sh`, 36 lines)

Not `dpkg` tinkering by hand — it is a scripted source rebuild:

```bash
sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/ubuntu.sources
apt-get update -qq
apt-get install -y -qq build-essential devscripts equivs patch
apt-get source -qq mesa
cd mesa-*/
sed -i '0,/GALLIUM_DRIVERS += freedreno/s//GALLIUM_DRIVERS += freedreno\n\tconfflags_GALLIUM += -Dfreedreno-kmds=msm,kgsl/' debian/rules
grep -q 'freedreno-kmds=msm,kgsl' debian/rules
for p in "$here"/patches/mesa/*.patch; do patch -p1 --forward < "$p"; done
dch -l +droiddeck -D resolute "Enable the KGSL kernel interface for freedreno and Turnip."
apt-get build-dep -y -qq ./
dpkg-buildpackage -b -uc -us        # DEB_BUILD_OPTIONS="nocheck noddebs parallel=$(nproc)"
```

Key points that differ from a casual reading:

- It **appends** a `confflags_GALLIUM += -Dfreedreno-kmds=msm,kgsl` line after the *first*
  `GALLIUM_DRIVERS += freedreno` in `debian/rules` — Ubuntu's own defaults (incl. `msm`)
  stay; `kgsl` is added, not substituted.
- Patches apply in shell-glob order: `0001, 0003, 0004, 0006, 0007-clear, 0007-skip, 0008, 0009`.
  0001 must land before 0003 (same file `tu_knl_kgsl.cc`, line numbers shift).
- Target Mesa is whatever `ubuntu:26.04` (resolute) ships; `tools/ubuntu/README.md` states
  this is **Mesa 26.2**, and that two former patches are now in Ubuntu's 26.2 and were dropped:
  KGSL UBWC 5/6 (`0002`) and Icenowy Zheng's Zink depth/stencil swizzle fix, upstream
  `d55418dae7` (`0005`). Both are also ≥26.2, so they are likewise expected in Arch's 26.3.x
  (**UNVERIFIED** for 26.3.3 specifically — not in the patch set, nothing to dry-run).

## Patch inventory (8 files, `patches/mesa/`)

| Patch | Size | Files touched | Subject / first line | Author (header) |
|---|---|---|---|---|
| `0001-turnip-kgsl-allow-khr-display.patch` | 1154 B | `src/freedreno/vulkan/tu_knl_kgsl.cc` | `turnip/kgsl: keep the GPU when VK_KHR_display is enabled` — removes the `I can't KHR_display` refusal in `tu_knl_kgsl_load()` | maxjivi05, 2026-10-28 |
| `0003-turnip-kgsl-report-device-numbers-for-wsi.patch` | 2062 B | `tu_device.cc`, `tu_knl_kgsl.cc` | `turnip/kgsl: report the KGSL device numbers for WSI` — enables `VK_EXT_physical_device_drm` for KGSL, fills major/minor from `fstat(fd)` (ported from Droid-Deck/Drivers `linux_kgsl_wsi.py`) | maxjivi05, 2026-10-28 |
| `0004-zink-recreate-every-sampler-view-surface-on-rebind.patch` | 3540 B | `src/gallium/drivers/zink/zink_context.c` | `zink: recreate every sampler view surface on rebind` — `init_sampler_view()` instead of only refreshing `image_view`; header: "Still present in Mesa main" | coffeemeist3r, 2026-11-04 |
| `0006-zink-reclaim-freed-memory-while-the-client-is-idle.patch` | 5467 B | `zink_bo.c`, `zink_types.h`, `src/util/pb_slab.c`, `pb_slab.h` | `zink: reclaim freed slab entries and cached buffers while the client is idle` — adds `pb_slabs_reclaim_all()` public wrapper + idle reclaim thread (1 s after last alloc; Steam UI held 500–700 MiB KGSL) | (no From/Date header) |
| `0007-zink-clear-batch-usage-of-freed-slab-entries.patch` | 2153 B | `zink_bo.c` | `zink: clear batch usage of freed slab entries` — header explicitly: minimal alternative for Mesa **26.0**, "drop it once DroidDeck moves to Mesa >= 26.2" (upstream fix `fa867cf18`, MR !41936) | (no From/Date header) |
| `0007-zink-skip-pre-sync-barrier-for-foreign-queue-images.patch` | 1572 B | `zink_context.c` | `zink: skip pre_sync_transfer_barrier for foreign-queue images` — early return when `res->queue == VK_QUEUE_FAMILY_FOREIGN_EXT` | (no From/Date header) |
| `0008-zink-update-pipeline-when-only-vertex-input-changes.patch` | 2023 B | `src/gallium/drivers/zink/zink_draw.cpp` | `zink: update the pipeline when only the vertex input state changes` — **backport** of upstream `6abefa5177` (Leon Seemann, MR !45132, issue #16562), adapted "[Backported to Mesa 26.0/26.2: `update_gfx_pipeline()` returns pipeline_changed there]" | Leon Seemann, 2026-10-12 |
| `0009-zink-skip-dmabuf-implicit-sync-without-a-semaphore.patch` | 2612 B | `zink_screen.c`, `zink_batch.c` | `zink: skip dma-buf implicit sync when no exportable semaphore can be created` — null-semaphore guard + bound the import loop by `num_sems`; header: "Both are still present in Mesa main" | The412Banner, 2026-11-24 |

## The KGSL meson flag — verified

Mesa 26.3.3 `meson.options` (extracted from the tarball whose SHA-256 matches ALARM's
`sha256sums[0]`, `36d5dd6f…df025`):

```
# Note that the freedreno gallium driver doesn't support KGSL.
# On those systems, zink with Turnip should be used instead.
option('freedreno-kmds', type : 'array', value : ['msm'],
       choices : ['msm', 'kgsl', 'virtio', 'wsl'], ...)
```

Two consequences:

1. `kgsl` is a valid choice in 26.3.3 — same flag DroidDeck's sed produces
   (`-Dfreedreno-kmds=msm,kgsl`).
2. KGSL enables **Turnip only**. The gallium freedreno driver does not use KGSL; OpenGL
   goes through **Zink on Turnip**. That matches DroidDeck's design (Zink/EGL stay on the
   distro Mesa; only Turnip needs KGSL).

## Arch/ALARM PKGBUILD modification

ALARM's `build()` already sets `-D freedreno-kmds=msm,virtio`, `-D gallium-drivers=all`
(includes `zink` + `freedreno`), and its `vulkan-drivers` list already includes `freedreno`.
ALARM-specific deltas vs upstream Arch: `-D intel-rt=disabled`, `-D teflon=true`.
`prepare()` auto-applies every `*.patch` named in `source=()` with `patch -Np1`, in
`source=` order.

So the port is an **in-place edit**, not an append (appending a second
`-Dfreedreno-kmds=msm,kgsl` later in the array would make the last value win and silently
drop `virtio`/Venus; editing in place is also what the sed in their script semantically does):

```diff
--- a/PKGBUILD
+++ b/PKGBUILD
@@ build() — local meson_options=(
     -D b_ndebug=true
-    -D freedreno-kmds=msm,virtio
+    -D freedreno-kmds=msm,kgsl,virtio
     -D gallium-drivers=all
```

And register the (refreshed, see next section) patches in `source=()` + `sha256sums=()` —
`prepare()` will apply them in array order. Keep the two `0007-*` filenames distinct in the
array (they already are). Package version bump: follow ALARM practice (`pkgrel` bump;
their `prepare()` stamps `VERSION` as `$_pkgver-arch$epoch.$pkgrel`).

## Do their .patch files apply to Arch's Mesa 26.3.3? — verified dry-run

Method: downloaded `mesa-26.3.3.tar.xz` from archive.mesa3d.org (SHA-256 verified against
ALARM PKGBUILD above), extracted only the touched files, and ran a sequential
`git apply --check` → `git apply -p1` per patch in DroidDeck glob order, in a scratch git
repo. **`git apply` has no fuzz**; ALARM's `prepare()` uses GNU `patch -Np1` (fuzz 2), so
these results are conservative — a FAIL here means "needs a refresh", and one case
(0001) might pass under GNU patch fuzz. There is no GNU patch binary on this Windows box,
so fuzz acceptance is **UNVERIFIED**; the context differences below are real either way.

| Patch | vs Mesa 26.3.3 | Why / what the refresh is | Action for Arch |
|---|---|---|---|
| `0001` | ❌ fails | Guard still present (`tu_knl_kgsl.cc:1902` in 26.3.3) but trailing context changed: C cast `(struct tu_physical_device *) vk_zalloc(...)` became `static_cast<...>(vk_zalloc(...))` | **Keep, trivial refresh** (update 3 context lines) |
| `0003` | ❌ fails (hunk 1) | `tu_device.cc`: 26.3.3 inserts `.EXT_pipeline_robustness = true,` between the hunk's context lines (inner-context mismatch — GNU fuzz won't save this). `tu_knl_kgsl.cc` hunks OK (offset +115) | **Keep, trivial refresh** (add the new line to context) |
| `0004` | ✅ applies (offset +364) | — | **Keep as-is** |
| `0006` | ❌ fails (zink_bo.c) | `zink_bo_create()` gained a `struct zink_clientptr_heap *` parameter in 26.3.3 and the slab-init path changed; `pb_slab.c/.h` and `zink_types.h` hunks are individually clean; the feature is **not** upstream (`alloc_serial` absent in 26.3.3) | **Keep, moderate refresh** (rebase first + init/deinit hunks onto new signatures) |
| `0007-…clear-batch…` | ❌ fails, and **obsolete** | `bo_slab_destroy()` restructured in 26.3.3; upstream fix `fa867cf18` (≥26.2, per-submission header `submit_count` stale-usage check present at `zink_bo.c:158-160` in 26.3.3) supersedes it — the patch header itself says drop ≥26.2 | **Drop** |
| `0007-…skip-pre-sync…` | ✅ applies (offset +305) | — | **Keep as-is** |
| `0008` | ❌ fails, and **already upstream** | 26.3.3 `zink_draw.cpp:755-763` already has the main-form fix (`vertex_input_changed`, `pipeline_idx_changed`, `update_gfx_pipeline(..., &pipeline_changed)`); this file is only the 26.0/26.2 backport shape | **Drop** |
| `0009` | ⚠️ partial | `zink_screen.c` hunk applies (offset +82); `zink_batch.c` hunk fails — the dma-buf export loop was restructured (`hash_table_foreach`, extra `write` param to `zink_screen_import_dmabuf_semaphore`, now at `zink_batch.c:831-839`), but the unbounded `sem[i++]` is **still there** | **Keep, moderate refresh** (re-apply the `num_sems` bound to the new loop) |

Net Arch patch set: **keep 0001, 0003, 0004, 0006, 0007-skip, 0009** (two as-is, four after
the refreshes above); **drop 0007-clear and 0008**. That also matches the pattern in
upstream DroidDeck itself: when Ubuntu's Mesa caught up, they deleted 0002/0005 rather
than carrying them.

Unverified leftovers: (a) GNU-patch fuzz acceptance of 0001; (b) refreshed 0006/0009 need a
real compile in `makepkg` (context-clean ≠ builds — e.g. 0006's new thread must match
26.3.3's `zink_bo_init`/`clientptr_heap` plumbing); (c) 0002/0005 fixes present in 26.3.3
(assumed from "≥26.2", not checked).

## Build cost in CI

Estimates (**UNVERIFIED** on our CI — this repo has no ARM workflow yet to time):

- ALARM `mesa` as-is (all gallium + all vulkan drivers, rusticl, docs) on a 4-vCPU native
  arm64 runner: roughly **90–180 min**. Cross-compiling under qemu emulation multiplies
  that several-fold — don't.
- Reference point: DroidDeck's own `.github/workflows/build-ubuntu-runtime.yml` runs the
  Mesa+KWin deb build in one `ubuntu:26.04` docker invocation on `ubuntu-24.04-arm` with
  `timeout-minutes: 240` — i.e. their Mesa build alone is on the order of 1–2 h there.
- A trimmed variant (gallium `freedreno,zink,swrast`; vulkan `freedreno,swrast`; no
  rusticl/opencl/docs) should land near **30–50 min**, but then it stops being "Arch mesa
  + KGSL" and becomes a fork — only do that if the rootfs doesn't need the other drivers.

Strategy:

1. **Separate CI job**, triggered only when `pkgver`, the PKGBUILD, or any patch file
   changes (path-filtered). The app/rootfs pipeline consumes the published
   `.pkg.tar.zst` artifact; it must never rebuild Mesa per app build.
2. Cache key = `pkgver` + SHA-256 of PKGBUILD + SHA-256 of the patch set. Cache: the
   Mesa tarball + Meson subproject crates (`MESON_PACKAGE_CACHE_DIR` in the PKGBUILD),
   plus `ccache` (helps most after a patch refresh, less on a version bump).
3. `timeout-minutes: 240` minimum for the untrimmed build; upload `mesa-*.pkg.tar.zst`,
   `vulkan-freedreno-*.pkg.tar.zst`, `.SRCINFO` as the job artifact.
4. Native arm64 runner only (e.g. GitHub `ubuntu-24.04-arm` class or ALARM-style builder);
   `makepkg` inside an Arch ARM container/chroot as DroidDeck does with `ubuntu:26.04`.

## Runtime requirement: `/dev/kgsl-3d0` reachable by the app uid

Turnip's KGSL backend `open()`s `/dev/kgsl-3d0` directly from the guest process, which
under proot runs with the **host app's uid** — so stock-Android DAC + SELinux decide, not
anything in the guest. 0003 then `fstat()`s that fd for the WSI device numbers, so open
must succeed first. On many Qualcomm devices the node is world-accessible
(`crw-rw-rw- system graphics`), but some OEM builds restrict it — **UNVERIFIED on the
target vivo SM8635; no device access from this subagent.** Checks for the main session:

```bash
adb shell 'ls -lZ /dev/kgsl-3d0; getenforce; id'
adb logcat -d | grep -i 'avc.*kgsl'        # SELinux denials mentioning the kgsl device label
# app-uid verdict (needs a debuggable build for run-as):
adb shell run-as <appId> sh -c 'exec 3<>/dev/kgsl-3d0 && echo OPEN_OK || echo OPEN_FAIL'
```

Caveats: `adb shell` runs as the `shell` uid, which often *can* open nodes an app cannot —
`shell` success proves nothing; only the `run-as` (or an on-device proot `vulkaninfo`)
test counts. If the node is `0660 system:graphics`, an ordinary app uid (no supplementary
`graphics` gid, stock SELinux app domain) will be denied and there is no guest-side fix —
that outcome would kill the KGSL route on that device and must be known before investing
in the CI build above.

## Staging contents

```
patches/mesa/0001-turnip-kgsl-allow-khr-display.patch
patches/mesa/0003-turnip-kgsl-report-device-numbers-for-wsi.patch
patches/mesa/0004-zink-recreate-every-sampler-view-surface-on-rebind.patch
patches/mesa/0006-zink-reclaim-freed-memory-while-the-client-is-idle.patch
patches/mesa/0007-zink-clear-batch-usage-of-freed-slab-entries.patch
patches/mesa/0007-zink-skip-pre-sync-barrier-for-foreign-queue-images.patch
patches/mesa/0008-zink-update-pipeline-when-only-vertex-input-changes.patch
patches/mesa/0009-zink-skip-dmabuf-implicit-sync-without-a-semaphore.patch
PORT-NOTES.md   (this file)
ATTRIBUTION.md  (provenance, license, per-file hashes/URLs)
```
