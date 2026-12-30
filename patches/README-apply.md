# Applying these patches (maintainer brief)

Full per-patch table, provenance and license block: see `INDEX.md`.
Source: DroidDeck (`gitlab.com/droiddeck/DroidDeck`,
`tools/ubuntu/patches/`), GPL-3.0, fetched 2026-12-30. Keep the
attribution in `INDEX.md` when copying this directory into the rootfs repo.

## Mesa (`mesa/`) — for the future `--with-kgal-mesa` flag

Not wired into `build-rootfs.sh` yet. When implementing the flag:

1. Get the Arch Mesa source tree for the exact version being installed.
2. In that tree, before `meson setup`:
   `for p in /path/to/patches/mesa/*.patch; do patch -p1 < "$p"; done`
   (glob order = apply order; both `0007-` files are included).
   Dry-run first; a reject must fail the build, not be fuzzed away silently.
3. Add `-Dfreedreno-kmds=msm,kgsl` to the Meson options — without it the
   Turnip/KGSL patches (`0001`, `0003`) are not compiled in.
4. Build with `makepkg` and install the package into the rootfs instead
   of the stock `mesa`.
5. Before carrying each patch, check whether the target Mesa already has
   the fix upstream (notably `0007-zink-clear-…` is only for Mesa 26.0;
   `0004`, `0008`, `0009` say the bug was still in Mesa main when written).

## KWin (`kwin/`) — DEFERRED

Reference only. Do not apply to Arch `kwin` until the guest-desktop
decision includes KDE/KWin; then re-check against the then-current
Arch `kwin` package and build it the same way (`patch -p1` in the KWin
source tree before building).

## Proot

Proot patches are not here — see the separate staging module
`modules/m3-proot-patches`.
