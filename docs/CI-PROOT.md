# CI staging — proot artifacts into the app

Staging only (`modules/m3-ci/` in the app repo): `build-proot.yml` is
meant for the **ArchBox-rootfs** repo later, `WORKFLOW-NOTES.md`
documents its existing `build-rootfs.yml`. Nothing here is wired up yet;
the app-repo workflow that fetches proot automatically comes later.

## 1. Get the artifacts (maintainer, manual for now)

Option A — workflow artifact (7-day retention, download promptly):

1. ArchBox-rootfs repo → **Actions → Build proot (aarch64) → Run workflow**
   (tick *publish_release* only if you also want option B).
2. Open the finished run → **Artifacts → `proot-arm64-v8a`** → download
   the zip. It contains exactly two files at its root:
   `libproot.so`, `libproot-loader.so`.

Option B — release (keeps the files and adds `SHA256SUMS.txt`):

1. Same run with *publish_release* ticked → a `proot-<date>` release is
   cut in the ArchBox-rootfs repo with both `.so` files + `SHA256SUMS.txt`.
2. Download the three assets, then verify:

   ```sh
   sha256sum -c SHA256SUMS.txt
   ```

## 2. Place into the app `jniLibs`

Target (the app already restricts `abiFilters` to `arm64-v8a` and uses
legacy jniLibs packaging, so the `.so` files ship as real files):

```
app/src/main/jniLibs/arm64-v8a/libproot.so
app/src/main/jniLibs/arm64-v8a/libproot-loader.so
```

```powershell
# PowerShell (maintainer PC)
New-Item -ItemType Directory -Force app/src/main/jniLibs/arm64-v8a
Copy-Item .\libproot.so        app/src/main/jniLibs/arm64-v8a\
Copy-Item .\libproot-loader.so app/src/main/jniLibs/arm64-v8a\
```

```sh
# bash equivalent
mkdir -p app/src/main/jniLibs/arm64-v8a
cp libproot.so libproot-loader.so app/src/main/jniLibs/arm64-v8a/
```

Sanity checks before committing: both files present **side by side**
(the loader must sit next to `libproot.so`), `git status` shows only
these two new files, and they are AArch64 builds from the pinned NDK
27.0.12077973 run — not rebuilt ad hoc on another toolchain.

Later (not now): an app-repo workflow can fetch the `proot-<date>`
release from ArchBox-rootfs unattended. Until then, steps above are the
deliberate manual gate.

## 3. Provenance / attribution — do not skip

- **Termux proot is GPL** — keep its copyright/license notice with the
  shipped binaries in the app's third-party notices.
- **DroidDeck patches are GPL-3** — same treatment; the patch set and
  `tools/proot/build.sh` (with its pinned proot tarball version +
  SHA256) stay published in ArchBox-rootfs as the source/build record.
- Record the exact proot version, patch provenance, and build date in
  the release notes and in `docs/licenses-audit.md` before any public
  release; that audit gate is still open (TODO ship notices).
- Do not claim ownership of proot or the patches; ArchBox claims only
  its own integration work.
