# patches/mesa-kgsl — placeholder

Optional KGAL patches for the experimental `--with-kgal-mesa` build in
`build-rootfs.sh` (see `build_kgal_mesa_in_rootfs` there, and
`DIFF-NOTES.md`).

- Place `*.patch` files here (e.g. `0001-...patch`). They are copied into
  the guest at `/tmp/archbox-mesa-patches/` and applied in filename order
  with `patch -p1` inside the extracted Mesa tarball, before
  `meson setup ... -Dfreedreno-kmds=msm,kgsl`.
- This directory currently contains **no patches**: the flag-only rebuild
  (upstream tarball of the exact version shown by `pacman -Q mesa` in the
  guest) is the intended fallback.
- TODO: port the patches from `m3-mesa-kgsl` once that module's Mesa tree
  is portable to this pinned-version tarball flow; until then an empty
  patch set is expected and safe (nothing is applied).

Do not add tarballs, PKGBUILDs, or build output here — patches only.
