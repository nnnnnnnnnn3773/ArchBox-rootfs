# m3-kwin — DroidDeck KWin patches vs ArchBox (wnwayland)

Date: 2026-12-30. Staging report only. No code in `app/` was touched; nothing was built or run on a device.

## Verdict

**Defer / skip now.** Do not adopt the DroidDeck KWin patches for the current labwc/weston plan.
They are KWin-nested-backend fixes, not generic host requirements, and two of the four are already
superseded upstream in the KWin 6.8 line that ALARM ships.

If KDE Plasma later becomes the target desktop:

- Rebase **only 0001** (nested scale) and **0003** (scroll source) onto ALARM kwin 6.8.x, adapted to the 6.8 signatures.
- **Skip 0002 and 0004** unless a smoke test of stock 6.8 shows the old failure (see §4).
- Host-side wnwayland work is needed regardless of the patches: `axis_source` for scroll, a scaling
  model decision (fractional-scale protocol *or* ported 0001), and an exclusive-display decision
  vs `banner_desktop_v1` (§5, §6).

Effort to a credible Plasma first frame with basic input, *assuming labwc-in-wnwayland already works*:
roughly **1–2 weeks** (breakdown in §6). If labwc-as-client is still blocked (M1-TODO #6 is still
"remaining" in `docs/M1-TODO.md`), that blocks everything else and is the real critical path.

## 1. Method / sources

- GitLab API tree (recursive) for `tools/ubuntu/patches` in project `droiddeck/DroidDeck`:
  `https://gitlab.com/api/v4/projects/droiddeck%2FDroidDeck/repository/tree?path=tools/ubuntu/patches&recursive=true&per_page=100`
  → 4 blobs under `tools/ubuntu/patches/kwin/`, plus `mesa/` and `scrcpy-*` patches (out of scope).
- Raw fetch of each kwin patch and of `tools/ubuntu/build-debs.sh` from
  `https://gitlab.com/droiddeck/DroidDeck/-/raw/main/...`. Sizes below are raw `HEAD` Content-Length,
  cross-checked against fetched byte counts. One later raw fetch (tools/ubuntu/README.md) hit GitLab
  HTTP 429 rate-limiting; all four patches and build-debs.sh were already fully fetched before that.
- wnwayland side verified locally in `app/src/main/cpp/waylandcomp/src/compositor.c` (line refs below)
  and `app/src/main/cpp/waylandcomp/protocols/desktop-v1.xml`.
- Versions: `archlinuxarm.org/packages/aarch64/kwin` and `packages.ubuntu.com/resolute-updates/kwin-wayland`
  fetched directly; upstream 6.8 state from KDE/kwin `Plasma/6.8` branch raw files (see §4 caveats).

## 2. Patch inventory (GitLab `tools/ubuntu/patches/kwin/`)

`build-debs.sh` applies them in glob order to an `apt-get source kwin` tree and ships them as one
dch entry (verbatim, §Appendix A): *"Scale nested outputs, open the selected render node, forward scroll details."*

| Patch | Size | Lines | Touched files (from patch headers) | Diffstat in header |
|---|---|---|---|---|
| `0001-respect-nested-desktop-scale.patch` | 10433 B | ~184 | `src/backends/wayland/wayland_backend.cpp`, `wayland_egl_backend.cpp`, `wayland_layer.cpp`, `wayland_output.cpp`, `wayland_output.h` | 5 files, 55 insertions(+), 13 deletions(-) |
| `0002-select-explicit-nested-render-node.patch` | 1380 B | 30 | `src/backends/wayland/wayland_backend.cpp` | 1 file, 9 insertions(+) |
| `0003-forward-nested-scroll-source.patch` | 3577 B | ~79 | `src/backends/wayland/wayland_backend.cpp` | 1 file, 38 insertions(+), 4 deletions(-) |
| `0004-keep-tranches-of-the-main-device.patch` | 1678 B | 39 | `src/wayland-client/linuxdmabuf.cpp` | 1 file, 11 insertions(+), 9 deletions(-) |

All four: `From: maxjivi05 <maxjividen@gmail.com>`, dated 28 Oct 2026.

### What each patch changes

**0001 — Respect nested desktop scale.** KWin's Wayland (nested) backend normally *overwrites* the
output's logical scale with the host's fractional-scale suggestion (`m_pendingScale`, from
`wp_fractional_scale_v1.preferred_scale`); the KScreen/user scale setting is intentionally ignored
(comment in upstream code). When env `DROIDDECK_NESTED_SCALE` is set, the patch instead:

- keeps the configured scale in `applyChanges()` / `applyConfigure()`;
- adds `WaylandOutput::presentationScale()` (= `m_pendingScale` when gated on) and
  `mapToOutput()` (host-panel coords → output coords through `presentationScale()/scale()`, with transform);
- uses `presentationScale()` instead of `scale()` for the viewport destination in
  `wayland_output.cpp`, `wayland_layer.cpp`, and the EGL cursor layer;
- remaps pointer-motion, relative-pointer deltas, and touch down/move positions through
  `mapToOutput()` (also adds the missing subsurface offset for touch).

Without the env var the behaviour is upstream. This is the "nested output scaling" item.

**0002 — Select explicit nested render node.** In `WaylandBackend::initialize()`, after
`DrmDevice::open(dmabuf->mainDevice())` fails *and* `DROIDDECK_NESTED_SCALE` is set, fall back to a
single `KWIN_RENDER_NODES` entry if exactly one is configured. 9 lines, no other change.
This is the "render node selection" item — note it only fires when the host-advertised
`main_device` cannot be opened by the guest at all.

**0003 — Forward nested scroll source.** Fixes an upstream `// TODO: Send discreteDelta and source as well.`:
subscribes to KWayland `Pointer::axisSourceChanged` / `axisDiscreteChanged` / `axisStopped`, maps
Wheel/Finger/Continuous/WheelTilt, scales discrete deltas by 120, and emits them in
`pointerAxisChanged` instead of `0 / PointerAxisSource::Unknown`. No env gate. This is the
"scroll forwarding" item in the dch note (build-debs.sh summaries say "scroll source/discrete forwarding").

**0004 — Keep dmabuf tranches that target the main device.** In linux-dmabuf feedback parsing,
upstream resolves main and tranche device IDs via `drmGetDeviceFromDevId()` and drops the tranche
on failure or mismatch. The patch skips resolution entirely when `m_mainDeviceId == m_trancheDeviceId`
and keeps the tranche. This matters when the host advertises a device the guest cannot enumerate
(no `/dev/dri` in the guest, synthetic dev_t, KGSL-only host, …).

## 3. Do the patches depend on a DroidDeck-private host protocol?

**No.** Evidence from the patch contents themselves:

- No patch touches any `.xml`, generated protocol header, or protocol registry. Touched files are
  only KWin backend/client `.cpp`/`.h` (§2 table).
- No new `wl_global`, interface name, or wire request/event is introduced anywhere in the four diffs.
  The only new names are KWin-internal (`presentationScale()`, `mapToOutput()`) and env vars.
- The only DroidDeck-specific token is the **guest-process env var** `DROIDDECK_NESTED_SCALE`
  (0001, 0002) — set by the launcher inside the guest, not spoken on the Wayland wire.
  `KWIN_RENDER_NODES` (0002) is an upstream KWin env var.
- Standard protocols already assumed by upstream KWin code, merely *used differently*:
  - `wp_fractional_scale_v1.preferred_scale` → `m_pendingScale` (0001; listener exists upstream);
  - `wl_pointer` axis source/discrete/stop events, wl_pointer ≥ v5 (0003; KWayland client signals exist upstream);
  - `zwp_linux_dmabuf_feedback_v1` `main_device` / `tranche_target_device` (0002 via `dmabuf->mainDevice()`, 0004).
- `banner_desktop_v1` (ArchBox/wnwayland-private, §5) is never referenced — there is no patch, and
  no requirement, for a nested compositor to speak it. DroidDeck's host compositor is not patched
  by anything in these files; the patches only make KWin a better-behaved *standard* nested client.

Caveat: "no private protocol" ≠ "works against any host unchanged". The patches assume host
behaviours — a fractional-scale suggestion (0001), `axis_source` events (0003), a resolvable or
explicitly-selectable render node (0002/0004) — that wnwayland only partially provides (§5).

## 4. Versions: Ubuntu (patch target) vs ALARM (our guest)

| | Version | Source |
|---|---|---|
| Ubuntu 26.04 "resolute" kwin (release) | `4:6.6.4-0ubuntu1` | packages.ubuntu.com/resolute |
| Ubuntu 26.04 kwin (updates) | `4:6.6.6-0ubuntu0.1` / `4:6.6.7-0ubuntu0.1` | packages.ubuntu.com/resolute-updates (fetched: kwin-wayland `4:6.6.6-0ubuntu0.1`) |
| DroidDeck build | `6.6.7-0ubuntu0.1+droiddeck1` | DroidDeck-Components release asset names (search result, not fetched from GitLab) |
| ALARM kwin (aarch64, extra) | **`6.8.4-3`**, built 2026-12-20 | archlinuxarm.org/packages/aarch64/kwin (fetched 2026-12-30; rolling — cache showed 6.8.3-3 a month earlier) |

The patch headers carry no base-version string (only git index hashes, e.g. `557156e`, `e07e146`),
so "6.6.x, most likely 6.6.7 at their Oct-2026 build time" is an inference from build-debs.sh
(`apt-get source kwin` in an `ubuntu:26.04` container, `-D resolute`) and the `+droiddeck1` deb names.
**Exact point release: UNVERIFIED.**

ALARM is two Plasma feature releases ahead (6.6 → 6.7 → 6.8). Per-patch applicability, checked
against KDE/kwin `Plasma/6.8` branch raw sources fetched 2026-12-30 (GitHub mirror of invent.kde.org;
**not** verified against the ALARM binary — treat as strong evidence, not proof):

- **0001 — still needed in principle, needs rebase.** 6.8 `wayland_output.cpp` still has the
  "intentionally ignored" scale comment and unconditional `next.scale = m_pendingScale;`
  (lines 382–384, 475 in the fetched file); no `presentationScale()`/`mapToOutput()` exists.
  Context has drifted (uuid/replicationSource/dpmsMode lines added nearby), and 6.8 changed the
  `pointerAxisChanged` signature — expect fuzz/rejects with `patch -p1`, not a clean apply.
- **0002 — superseded upstream.** 6.8 `wayland_backend.cpp` now does
  `GpuManager::compatibleRenderDevice(dmabuf->mainDevice())`, and `GpuManager` reads
  `KWIN_RENDER_NODES` (added upstream in 6.7.4, commit `61aae217`). Whether the packaged 6.8.4
  wayland path honours it exactly as 0002 intended: **UNVERIFIED** (no build/run).
- **0003 — still needed in principle, needs adaptation.** 6.8 still carries the identical
  `// TODO: Send discreteDelta and source as well.` and emits discrete `0` + `Unknown`
  (lines 135–148), but the emit now has an extra `false` parameter (6.6 patch has one fewer).
  The semantics of the new parameter were **not verified** from the header during this pass —
  the porter must read 6.8 `pointerAxisChanged` before adapting.
- **0004 — superseded/refactored upstream.** 6.8 `linuxdmabuf.cpp` no longer early-returns on
  `drmGetDeviceFromDevId()` failure; `tranche_done` compares
  `GpuManager::compatibleRenderDevice()` results for main vs tranche and keeps formats when they
  are equal (including both-unresolved). For wnwayland's equal main/tranche dev_t that yields the
  same outcome 0004 wanted. **UNVERIFIED** on device / in the ALARM build.

Conclusion: applying the four patches verbatim to ALARM kwin 6.8.4-3 would be wrong — two are
obsolete, two need a real rebase. This is normal upstream drift, not a defect in the patches
for their 6.6 target.

## 5. wnwayland verification (what our host already does / lacks)

All refs: `app/src/main/cpp/waylandcomp/src/compositor.c` unless noted.

### banner_desktop_v1 — verified present, but irrelevant to a nested compositor

- Protocol: `protocols/desktop-v1.xml` — `set_desktop(surface)`, `set_window(surface, hwnd, x, y)`,
  `set_zorder(hwnds[])`. Header comment (compositor.c:4–19): Wine processes are separate clients;
  the desktop owner marks one surface, every process reports window positions + stacking order.
- Implementation: `desktop_impl` at lines 1437–1446; `desktop_set_window` stores `s->x/s->y`,
  `s->placed=1` (1410–1425); global created at v1, line 3403.
- Scene: desktop drawn first at 0,0 (2131); placed toplevels at `s->x, s->y` (2135);
  **if a desktop exists, unplaced toplevels are skipped** — "wait for its position" (2133).
  With no desktop, scene size = largest toplevel (1859–1876) and toplevels draw at 0,0 (2135 flag fallback).

Consequences for a guest desktop (labwc/weston/KWin are all ordinary `xdg_toplevel` clients here):

1. KWin/labwc/weston **never speak banner_desktop_v1** and need no patch to do so. In no-desktop
   mode a single fullscreen guest compositor is exactly the "largest window" case and displays fine.
2. If a Wine `banner_desktop` desktop is active on the *same* display/socket, a standard nested
   compositor's surface is unplaced → **invisible** (line 2133), and input routing prefers `g_desktop`.
   So DE session and Wine-desktop session must stay exclusive (separate wnwayland instance/socket,
   or no desktop created on the desktop display). Current plan runs labwc on `wayland-0` in the
   Desktop tab (`docs/M1-TODO.md` §6, slot not yet plugged) — presumed exclusive, **runtime behaviour UNVERIFIED**.

### Globals and behaviours relevant to the four patches

| Area | wnwayland today (verified in source) | Implication |
|---|---|---|
| `wl_output` | v4 global (3398); `bind_output` 1763–1779: geometry 340×190 mm, mode `g_output_w/h` (default 1920×1080), name `WinNative-1`, **`wl_output_send_scale(r, 1)` hardcoded**, done ≥v2. No `xdg_output`, no fractional-scale manager (no matches in `src/`). `wl_surface.set_buffer_scale` is a no-op stub (997). | KWin's `m_pendingScale` stays 1.0 → patch 0001 is mostly a no-op *unless* the host advertises fractional scale or the patch's user-scale path is used on purpose. Viewporter destinations *are* honoured (impl 1225–1246, applied 923–931, size precedence 571), which is the path 0001 uses for presentation. |
| `zwp_linux_dmabuf_v1` | v4 global (3400); feedback built 1650–1714: one tranche, `main_device` = `tranche_target_device` = dev_t of first stat-able `/dev/dri/renderD128|renderD129|card0`, else 0 (1641–1648; forced 0 by `BANNER_WAYLAND_NO_RENDER_NODE=1`). | Main == tranche always — precisely 0004's equal-ID case. Guest-side, 6.8 GpuManager handling (§4) should keep the tranche; on 6.6 it would have been dropped when the dev_t is unresolvable in-guest. If the guest *can* see `/dev/dri`, the advertised node must match the guest-visible node or 0002-style explicit selection matters. |
| `wl_seat` / pointer | v9 global (3402); capabilities = pointer\|keyboard only (2426) — **no touch advertised**, though `seat_get_touch` creates objects (2414–2416) and there are **no `wl_touch_send_*` calls** in the file. `scroll_event` (3012–3033) sends `axis_value120` (v8+) or `axis_discrete`, then `axis(steps*10)`, then frame — but **never `axis_source`, `axis_stop`, or `axis_relative_direction`**. | Patch 0003 has nothing to forward until the host sends `axis_source`: KWin-local fix alone does nothing here. Patch 0001's touch remapping is dead until true touch is advertised/forwarded (today Android touch is delivered as pointer motion, 2985–3002). |
| Other globals | Compositor v6, subcompositor, viewporter v1, xdg-shell v1, presentation-time v2, pointer-constraints, relative-pointer (3393–3406); data-device + data-control, text-input-v3, toplevel-icon, opt-in color-management, ahb (3407–3414 + ext files). **Absent:** fractional-scale, xdg-output, layer-shell, tearing-control, keyboard-shortcuts-inhibit, syncobj/timeline (grep: no matches in `src/`). | Most are probed optionally by KWin's wayland backend (warnings, not fatal — e.g. shortcuts-inhibit in a DroidDeck log snippet). Exhaustive nested-KWin requirement audit was **not** done; impact of each absence is **UNVERIFIED**. One concrete stub: `xdg_surface.get_popup` creates no resource at all (1357–1358) — harmless for a compositor-as-client (its own clients' popups terminate inside the guest), fatal-ish for any client that actually calls it. `xdg_toplevel` configure is sent as 0×0 (1294–1306); 6.8 KWin `applyConfigure` ignores empty sizes, so initial sizing must come from `wl_output` mode — plausible, **UNVERIFIED** on device. |

## 6. Recommendation and effort (if Plasma becomes the target)

**Now:** skip. Keep the labwc-first plan (`docs/M1-TODO.md` §6). None of the four patches is a
labwc/weston requirement; they fix KWin-backend quirks only. Do not carry a KDE patch queue for a
desktop nobody is targeting, against a rolling ALARM version that moves under you.

**Decision gate — Plasma becomes target desktop:**

1. **Smoke-test stock ALARM kwin 6.8.4 nested on wnwayland first** (0.5–1 d): which probes warn,
   does 0002/0004 really stay fixed via GpuManager, does the 0×0 configure + scale-1 output work.
   Log the globals KWin actually complains about before writing any host code.
2. **Host-side, regardless of guest patches** (benefits labwc/weston/Wine too):
   - `axis_source` (+ `axis_stop` where the input source ends) in `scroll_event` for pointer
     version ≥ 5; send `WHEEL` until Android-side source typing (wheel vs touchpad/finger) is
     known — that typing is **UNVERIFIED** from compositor.c (it only receives integer steps).
     ~0.5 d.
   - Scaling model, pick one: (a) accept `wl_output` scale 1 and run Plasma at 1× (zero host work,
     UI likely small on a high-DPI panel; KScreen scale slider alone won't help upstream-nested),
     or (b) port 0001 guest-side (below), or (c) implement `wp_fractional_scale_manager_v1`
     (+ consider `xdg_output_v1`) host-side — the standard-protocol route, but it requires an audit
     of the `set_buffer_scale` stub and `surface_size` precedence before advertising scale ≠ 1.
     ~2–4 d for (c) incl. testing; (b) is in the guest package below.
   - True touch (`WL_SEAT_CAPABILITY_TOUCH` + `wl_touch_send_down/motion/up`, IDs, ≥v6 shape/orientation
     optional) only if pointer-emulated touch proves insufficient for gestures. ~2–5 d. Optional.
   - dmabuf: make the advertised `main_device` match a guest-visible render node where one exists;
     rely on GpuManager/`KWIN_RENDER_NODES` otherwise. Audit-sized, ~0.5 d.
3. **Guest-side package:** ALARM PKGBUILD rebase of **0001 + 0003 only** onto kwin 6.8.x
   (rename `DROIDDECK_NESTED_SCALE` → an ArchBox/KWin-appropriate gate, keep it opt-in),
   adapting 0003 to the 6.8 `pointerAxisChanged` signature. Skip 0002/0004 unless step 1 shows
   the failure returning — then re-derive the intent on GpuManager rather than force-applying.
   Port + aarch64 build + nested smoke: ~2–4 d.
4. **banner_desktop:** no KWin-side work (impossible without inventing a patch to teach KWin a
   private protocol — not recommended). Keep DE and Wine-desktop sessions exclusive. Simultaneous
   display would be a host-side feature (e.g. treating a designated fullscreen guest-compositor
   toplevel as scene background); out of scope, not estimated.

Total to Plasma first frame + basic input/scale: ~1–2 weeks, *contingent on labwc-in-wnwayland
already working*. Plasma polish beyond that (popups host-side, tearing, lock-screen, Discover,
nested Xwayland, …) is **UNVERIFIED** and deliberately not estimated here.

### Honestly unverified items

- Nothing was patched, built, or run; no device test of any kind.
- Exact Ubuntu base point release of the patches (inferred 6.6.7, §4).
- 6.8 upstream state is from the KDE/kwin `Plasma/6.8` branch, not from ALARM `6.8.4-3` binaries;
  new `pointerAxisChanged` parameter semantics not read.
- Full list of globals a nested Plasma session needs from its host, and which absences are fatal.
- Android input-pipe source typing for scroll (wheel vs touchpad) and touch-vs-pointer intent.
- Whether ArchBox runs wnwayland per-session-type exclusively at runtime (desktop slot unplugged).
- Fractional-scale behaviour if wnwayland ever advertises it (buffer_scale stub, surface sizing).

## Appendix A — build-debs.sh (GitLab, verbatim excerpts)

```bash
apt-get source -qq kwin
cd kwin-*/
for p in "$here"/patches/kwin/*.patch; do patch -p1 --forward < "$p"; done
dch -l +droiddeck -D resolute "Scale nested outputs, open the selected render node, forward scroll details."
```

## Appendix B — patch header excerpts (short quotes, GitLab raw)

0001:
```
Subject: [PATCH] Respect nested desktop scale
 src/backends/wayland/wayland_backend.cpp     | 34 +++++++++++++++++++++++-----
 src/backends/wayland/wayland_egl_backend.cpp |  4 +++-
 src/backends/wayland/wayland_layer.cpp       |  2 +-
 src/backends/wayland/wayland_output.cpp      | 26 ++++++++++++++++----
 src/backends/wayland/wayland_output.h        |  2 ++
 5 files changed, 55 insertions(+), 13 deletions(-)
+        const QPointF absolutePos = qEnvironmentVariableIsSet("DROIDDECK_NESTED_SCALE")
+            ? output->mapToOutput(hostPosition)
+            : output->position() + hostPosition;
+qreal WaylandOutput::presentationScale() const
+    return qEnvironmentVariableIsSet("DROIDDECK_NESTED_SCALE") ? m_pendingScale : scale();
```

0002:
```
Subject: [PATCH] Select explicit nested render node
 src/backends/wayland/wayland_backend.cpp | 9 +++++++++
+        if (!m_drmDevice && qEnvironmentVariableIsSet("DROIDDECK_NESTED_SCALE")) {
+            const QStringList nodes = qEnvironmentVariable("KWIN_RENDER_NODES").split(QLatin1Char(':'), Qt::SkipEmptyParts);
+                m_drmDevice = DrmDevice::open(nodes.constFirst());
+                    qCWarning(KWIN_WAYLAND_BACKEND) << "Using explicitly selected nested render node" << nodes.constFirst();
```

0003:
```
Subject: [PATCH] Forward nested scroll source
 src/backends/wayland/wayland_backend.cpp | 42 +++++++++++++++++++++---
-    // TODO: Send discreteDelta and source as well.
+    connect(pointer, &Pointer::axisSourceChanged, this, [axisSource](Pointer::AxisSource source) {
+        Q_EMIT pointerAxisChanged(axis, delta, discrete, *axisSource, false, std::chrono::milliseconds(time), this);
+    connect(pointer, &Pointer::axisStopped, this, [this, axisSource](quint32 time, Pointer::Axis nativeAxis) {
```

0004:
```
Subject: [PATCH] Keep dmabuf tranches that target the main device
 src/wayland-client/linuxdmabuf.cpp | 20 +++++++++++---------
+    if (feedback->m_mainDeviceId != feedback->m_trancheDeviceId) {
         qCWarning(KWIN_WAYLAND_CLIENT, "drmGetDeviceFromDevId() failed");
         // TODO take multi GPU handling into account as well
         qCDebug(KWIN_WAYLAND_CLIENT, "Ignoring tranche from non-main device");
```

## Appendix C — wnwayland anchor points (for the follow-up work)

```
compositor.c:997    surface_set_buffer_scale = {} (stub)
compositor.c:1357   xdg_surface_get_popup = {} (creates no resource)
compositor.c:1399-1446  banner_desktop_v1 impl (set_desktop/set_window/set_zorder)
compositor.c:1641-1648  dmabuf_render_node(): renderD128/129/card0 else 0
compositor.c:1691-1714  dmabuf feedback: main==tranche_target==g_main_device, one tranche
compositor.c:1763-1779  bind_output: wl_output_send_scale(r, 1)
compositor.c:2131-2136  scene draw: desktop, then placed toplevels; unplaced skipped if desktop
compositor.c:2426   seat capabilities: POINTER|KEYBOARD (no TOUCH)
compositor.c:3012-3033  scroll_event: axis_value120/discrete+axis, no axis_source/axis_stop
compositor.c:3393-3414  wl_global_create list (no fractional-scale/xdg-output/layer-shell/tearing)
```
