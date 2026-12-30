# Patches index — DroidDeck Mesa/KWin patches for ArchBox-rootfs

Staging copy prepared 2026-12-30 for the future ArchBox-rootfs repo
(real Arch Linux ARM image). Files in `mesa/` are candidates for a future
`build-rootfs.sh --with-kgal-mesa` flag. Files in `kwin/` are **DEFERRED —
reference only**, not to be applied until a KDE/KWin decision is taken for
the guest desktop.

Proot patches are **not** in this directory: they are handled separately by
another agent in `modules/m3-proot-patches` (sibling staging module). This
index only references them; do not duplicate them here.

## License and provenance

- Source project: **DroidDeck**, https://gitlab.com/droiddeck/DroidDeck
- Source paths: `tools/ubuntu/patches/mesa/*.patch`,
  `tools/ubuntu/patches/kwin/*.patch`
- Source ref fetched: `main` @ `0170d0bc015dde9e023f8a4a072c5d4dfe8bba82`
  ("Merge branch 'fix/android17-bottom-screen' into 'main'", 2026-12-30)
- Fetched: 2026-12-30 via the GitLab API tree
  (`/api/v4/projects/droiddeck%2FDroidDeck/repository/tree?path=tools/ubuntu/patches&recursive=true`)
  and raw file downloads (`/-/raw/main/...`).
- License: **GPL-3.0** — the repo-root `LICENSE` file (blob
  `3ffac1c5e824569f52d526013fe8ea6422bc31ce`) is the GNU General Public
  License v3 text. Keep this attribution and the per-patch author headers
  when copying these files into the rootfs repo (e.g. in a
  `patches/NOTICE`/`3rdparty` note next to `patches/`).
- Per-patch authors are preserved inside each patch header (Mesa:
  maxjivi05, coffeemeist3r, Leon Seemann, The412Banner, and unattributed
  plain diffs; KWin: maxjivi05).

Fetch note (2026-12-30): five Mesa files initially failed over HTTP with
GitLab `429 Too Many Requests` (both `/-/raw/main/...` and API raw URLs).
They were recovered from a sparse `git clone` of the same GitLab repo at
the commit above; CRLF→LF normalisation of the clone working tree was
verified byte-identical against the seven files fetched via raw HTTP, so
all files below are the repo (LF) bytes. Sizes below are the raw/LF sizes.

How DroidDeck itself applies them (`tools/ubuntu/build-debs.sh`):
`apt-get source mesa|kwin`, then for each patch in glob order
`patch -p1 --forward < patch`, then `dpkg-buildpackage`. No upstream
version is pinned there — it takes whatever the Ubuntu archive provides.
The Mesa patch headers themselves target the **Mesa 26.0/26.2 series**
(see per-patch notes). KWin patch headers state no base version.

## Mesa patches (`patches/mesa/`)

Apply order = lexicographic glob order, as in DroidDeck's build script.
Note the numbering gaps (no `0002`, no `0005` in the source tree) and the
two distinct `0007-` files — both are real and both are included.

| File | Target (from patch headers/diff paths) | Size (bytes) | Applies-to / porting notes (Ubuntu debian Mesa → Arch PKGBUILD meson) |
|---|---|---:|---|
| `0001-turnip-kgsl-allow-khr-display.patch` | Mesa Turnip (freedreno Vulkan) KGSL, `src/freedreno/vulkan/tu_knl_kgsl.cc` — "turnip/kgsl: keep the GPU when VK_KHR_display is enabled" (maxjivi05) | 1154 | Small deletion-only patch; should apply to Arch Mesa with at most fuzz. **Prerequisite:** only compiled in when freedreno is built with the KGSL kernel driver — DroidDeck adds `-Dfreedreno-kmds=msm,kgsl` via a `debian/rules` sed (`tools/ubuntu/build-debs.sh:16`); the Arch port needs the equivalent Meson option, otherwise this patch is dead code. Low effort. |
| `0003-turnip-kgsl-report-device-numbers-for-wsi.patch` | Mesa Turnip KGSL, `src/freedreno/vulkan/tu_device.cc`, `src/freedreno/vulkan/tu_knl_kgsl.cc` — "turnip/kgsl: report the KGSL device numbers for WSI" (maxjivi05; header says ported from `Droid-Deck/Drivers` `linux_kgsl_wsi.py`) | 2062 | Exposes `VK_EXT_physical_device_drm` for KGSL (`device->has_local`). Check the `has_local` field / `is_kgsl()` helper exist unchanged in the target Mesa version before applying. Same KGSL build-option prerequisite as 0001. Low–medium effort. |
| `0004-zink-recreate-every-sampler-view-surface-on-rebind.patch` | Mesa Zink, `src/gallium/drivers/zink/zink_context.c` — "zink: recreate every sampler view surface on rebind" (coffeemeist3r) | 3540 | Header: "Still present in Mesa main" (at authoring time) → **check upstream first**; if the target Arch Mesa already contains the fix, drop this patch instead of carrying it. If not, expect possible context drift in `rebind_image()`/`zink_rebind_all_images()`. Medium effort. |
| `0006-zink-reclaim-freed-memory-while-the-client-is-idle.patch` | Mesa Zink + slab allocator, `src/gallium/drivers/zink/zink_bo.c`, `zink_types.h`, `src/util/pb_slab.c`, `pb_slab.h` — plain diff (no `From:` header), "zink: reclaim freed slab entries and cached buffers while the client is idle" | 5467 | Largest Mesa patch; adds an idle reclaim thread touching `pb_slab`. Highest conflict risk against a newer Arch Mesa if upstream reworked slab reclaim — rebase carefully and test for threading/lifetime issues. Medium–high effort. |
| `0007-zink-clear-batch-usage-of-freed-slab-entries.patch` | Mesa Zink, `src/gallium/drivers/zink/zink_bo.c` — "zink: clear batch usage of freed slab entries" | 2153 | Header is explicit about version: a minimal alternative **for the Mesa 26.0 series**; upstream fixed the same issue in Mesa 26.2 (commit `fa867cf18…`, MR !41936, needs 26.1 `submit_count` tracking). **Drop this patch if the Arch Mesa is ≥ 26.2 containing that commit**; only carry it for a 26.0-series Mesa. Low effort if kept. |
| `0007-zink-skip-pre-sync-barrier-for-foreign-queue-images.patch` | Mesa Zink, `src/gallium/drivers/zink/zink_context.c` — plain `---/+++` diff, "zink: skip pre_sync_transfer_barrier for foreign-queue images" | 1572 | Two-line guard (`VK_QUEUE_FAMILY_FOREIGN_EXT`). Distinct from the other `0007-` patch despite the duplicate prefix. Low effort; watch for context drift around `pre_sync_transfer_barrier()`. |
| `0008-zink-update-pipeline-when-only-vertex-input-changes.patch` | Mesa Zink, `src/gallium/drivers/zink/zink_draw.cpp` — "zink: update the pipeline when only the vertex input state changes" (Leon Seemann; upstream Mesa issue 16562 / MR 45132) | 2023 | Header: "[Backported to Mesa 26.0/26.2: `update_gfx_pipeline()` returns `pipeline_changed` there.]" → likely already upstream in a current Arch Mesa; **verify and drop if present**. Low effort. |
| `0009-zink-skip-dmabuf-implicit-sync-without-a-semaphore.patch` | Mesa Zink, `src/gallium/drivers/zink/zink_screen.c`, `zink_batch.c` — "zink: skip dma-buf implicit sync when no exportable semaphore can be created" (The412Banner) | 2612 | Header: "Both are still present in Mesa main" (at authoring time) → check upstream status in the target version before carrying. Low–medium effort. |

## KWin patches (`patches/kwin/`) — DEFERRED, reference only

Do not apply these to Arch's `kwin` package unless/until the guest desktop
decision includes KWin. They were written for DroidDeck's nested-Wayland
setup (KWin running as a Wayland client of the host compositor) and are
gated on the `DROIDDECK_NESTED_SCALE` environment variable in the first
two patches.

| File | Target (from patch headers/diff paths) | Size (bytes) | Notes |
|---|---|---:|---|
| `0001-respect-nested-desktop-scale.patch` | KWin Wayland backend: `src/backends/wayland/wayland_backend.cpp`, `wayland_egl_backend.cpp`, `wayland_layer.cpp`, `wayland_output.cpp`, `wayland_output.h` — "Respect nested desktop scale" (maxjivi05) | 10433 | Largest KWin patch (5 files, +55/−13). Behaviour gated on `DROIDDECK_NESTED_SCALE`. |
| `0002-select-explicit-nested-render-node.patch` | KWin Wayland backend: `src/backends/wayland/wayland_backend.cpp` — "Select explicit nested render node" | 1380 | Falls back to a single `KWIN_RENDER_NODES` entry when the dmabuf main device cannot be opened; gated on `DROIDDECK_NESTED_SCALE`. |
| `0003-forward-nested-scroll-source.patch` | KWin Wayland backend: `src/backends/wayland/wayland_backend.cpp` — "Forward nested scroll source" | 3577 | Forwards pointer axis source/discrete values (+38/−4). |
| `0004-keep-tranches-of-the-main-device.patch` | KWin Wayland client: `src/wayland-client/linuxdmabuf.cpp` — "Keep dmabuf tranches that target the main device" (filename spelling as in source) | 1678 | Skips the device-equality check when main/tranche device ids match (+11/−9). |

Version context: diff paths use the KWin 6 tree layout
(`src/backends/wayland/…`, `src/wayland-client/…`); no exact base version
is stated in the patch headers or in `tools/ubuntu/build-debs.sh`
(`apt-get source kwin`, unpinned Ubuntu source). Re-verify against the
then-current Arch `kwin` package before any future use.

## Not copied (out of scope for this directory)

- `tools/ubuntu/patches/scrcpy-display-focus.patch` and
  `scrcpy-shortcut-exit.patch` exist in the same source directory but are
  scrcpy patches, not Mesa/KWin — excluded here, listed for completeness.
- Proot patches: separate staging module `modules/m3-proot-patches`
  (another agent). Reference only; not duplicated in `patches/`.

## SHA-256 of staged files (LF bytes, fetched 2026-12-30)

```
aaafb9562954eb9117dc484722bd4b710aae5bcaf5e5c70e6d3b0acefe511a46  mesa/0001-turnip-kgsl-allow-khr-display.patch
e57018c66e6fd69e538b700757d943d84cedf3580e3b00bc878cbf8c8073e167  mesa/0003-turnip-kgsl-report-device-numbers-for-wsi.patch
b15b2d32c1afaf9e6458ae1f4ce4d8f87a244f6eaaec37a5dbf91a0bcf284e11  mesa/0004-zink-recreate-every-sampler-view-surface-on-rebind.patch
ef94de1fe87373d3c1ed3f7014fc44ce45f7a5508717eafb8d554927798cf82b  mesa/0006-zink-reclaim-freed-memory-while-the-client-is-idle.patch
a8094f55929dcb23c10ea1b9c5e818ad5d6934bf6ebaba389084cfe35a9f23e4  mesa/0007-zink-clear-batch-usage-of-freed-slab-entries.patch
207197400abc95129b3217ed19771cab7abdf8b6c9faead01c5cf5e5f290e287  mesa/0007-zink-skip-pre-sync-barrier-for-foreign-queue-images.patch
ec352fc079352f5127709d2dfee2de0fa14b9825db67fc8193270cd99bb6c354  mesa/0008-zink-update-pipeline-when-only-vertex-input-changes.patch
f96975c9e80e015cfa8216fe4ce2615f397bfa7170ed55ad3908421ef996dee7  mesa/0009-zink-skip-dmabuf-implicit-sync-without-a-semaphore.patch
c53f32eb06e2c4d7b56f10d1ce89da384a2d9b25865ea110e919fec83e88602b  kwin/0001-respect-nested-desktop-scale.patch
080e45e06e38bb2daa747ad182068a2316ae6f330052221baeb1265c56727dfd  kwin/0002-select-explicit-nested-render-node.patch
b3bd28d37b08534fbae58ad0185b37b674ca210c3e0dd8c6eecdf5c83cb5a858  kwin/0003-forward-nested-scroll-source.patch
dd39582ef94116ffd7fdfd1e37a8856fce1452690587dcfffe4520944ae9d9ac  kwin/0004-keep-tranches-of-the-main-device.patch
```

## Integration plan for the rootfs repo (future, not yet implemented)

Target: `build-rootfs.sh --with-kgal-mesa` in ArchBox-rootfs. The current
`build-rootfs.sh` has no such flag — it pacstraps the stock `mesa` package
from `packages.txt` and runs `provision.sh` in the guest. This staging
directory deliberately does not modify it; the main session copies
`patches/` into the rootfs repo and implements the flag there.

Sketch for the maintainer implementing the flag:

1. Parse `--with-kgal-mesa` in `build-rootfs.sh`; thread it through the
   Docker re-invocation (`run_in_docker` inner args). The script dir is
   already bind-mounted read-only as `/work` in Docker mode, so a
   repo-root `patches/` directory is visible inside the build container.
2. On the (ARM) build host/container, fetch the Arch Mesa sources matching
   the version that will be installed (e.g. `asp export mesa` or the
   ALARM/Arch `mesa` PKGBUILD + tarball), pinned to the exact version —
   record that version in `patches/INDEX.md` when porting.
3. In the Mesa source tree, **before `meson setup`** (i.e. in the
   PKGBUILD `prepare()` step equivalent):
   `for p in patches/mesa/*.patch; do patch -p1 < "$p"; done`
   First run `patch -p1 --dry-run` for each; fail the build loudly on any
   reject instead of silently masking it with `--forward`. Drop patches
   already upstream in the target version (see per-patch notes:
   `0007-zink-clear-…` for Mesa ≥ 26.2; check `0004`, `0008`, `0009`).
4. Add the KGSL build option to the Meson invocation:
   `-Dfreedreno-kmds=msm,kgsl` (equivalent of DroidDeck's `debian/rules`
   sed). Without it the Turnip/KGSL patches have no effect.
5. Build the package (`makepkg` for aarch64 on the ARM runner/container)
   and install the resulting `mesa` package into the rootfs in place of
   the stock one (e.g. `pacman -U` inside the chroot before
   `provision.sh`, or via a local repo dir added for the pacstrap step).
   Without `--with-kgal-mesa`, builds stay exactly as today (stock Mesa).
6. KWin: no flag, no build step. `patches/kwin/` stays reference-only
   until the KDE decision; revisit then against the current Arch `kwin`.
