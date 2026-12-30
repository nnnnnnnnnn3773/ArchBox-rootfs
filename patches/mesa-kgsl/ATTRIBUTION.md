# Attribution — DroidDeck Mesa patch set (staged copies)

All files under `patches/mesa/` are verbatim copies from the **DroidDeck** project,
**GPL-3.0** (repo `LICENSE` at the pinned commit is the GNU General Public License v3,
blob `3ffac1c5e824569f52d526013fe8ea6422bc31ce`, SHA-256
`a4874def444c8ecba99b613a60431b78f6e8931f7713efcc78312eda9ced811f`).
Distributing builds that include these patches must honor GPL-3.0 (source availability
for the patched Mesa, license notice). Individual patches carry their own author headers
(noted per file); `0008` is a backport of an upstream Mesa commit by Leon Seemann
(Mesa is MIT-licensed; the backport was prepared by DroidDeck).

## Source repository

| | |
|---|---|
| Host / project | GitLab `droiddeck/DroidDeck` (project id `90847798`) |
| Web | https://gitlab.com/droiddeck/DroidDeck |
| Pinned commit (`main`, 2026-12-30T17:52:04Z) | `0170d0bc015dde9e023f8a4a072c5d4dfe8bba82` |
| Commit URL | https://gitlab.com/droiddeck/DroidDeck/-/commit/0170d0bc015dde9e023f8a4a072c5d4dfe8bba82 |
| Upstream path | `tools/ubuntu/patches/mesa/` (tree API: `projects/90847798/repository/tree?path=tools%2Fubuntu%2Fpatches&recursive=true`) |
| Fetched | 2026-12-30, byte-accurate (git blob SHA-1 of each local copy equals the tree blob ID at the pinned commit) |
| Build script cited in PORT-NOTES | `tools/ubuntu/build-debs.sh` (blob `ab54b2e6d8da3ff6b50b64b26c9b5e665b6b4a2d`) — https://gitlab.com/droiddeck/DroidDeck/-/blob/0170d0bc015dde9e023f8a4a072c5d4dfe8bba82/tools/ubuntu/build-debs.sh |
| README cited in PORT-NOTES | `tools/ubuntu/README.md` (blob `401b7263ff8590403a8157026b99080004d1edca`) — https://gitlab.com/droiddeck/DroidDeck/-/blob/0170d0bc015dde9e023f8a4a072c5d4dfe8bba82/tools/ubuntu/README.md |

Note: a GitHub mirror (`Droid-Deck/DroidDeck`) exists and lags GitLab — at fetch time
`0007-zink-clear-batch-usage-of-freed-slab-entries.patch` returned 404 on GitHub `main`.
GitLab at the pinned commit above is the source of truth for these copies.

## Per-file provenance (GPL-3.0, DroidDeck)

Blob URL = `https://gitlab.com/droiddeck/DroidDeck/-/blob/0170d0bc015dde9e023f8a4a072c5d4dfe8bba82/tools/ubuntu/patches/mesa/<name>`;
raw URL = same with `/-/raw/`.

| Local file (`patches/mesa/`) | Git blob SHA-1 | Size | SHA-256 | Author (patch header) |
|---|---|---|---|---|
| `0001-turnip-kgsl-allow-khr-display.patch` | `16a72ae829be6360ceebdbca55a612489b9d2302` | 1154 B | `aaafb9562954eb9117dc484722bd4b710aae5bcaf5e5c70e6d3b0acefe511a46` | maxjivi05 ⟨maxjividen@gmail.com⟩ |
| `0003-turnip-kgsl-report-device-numbers-for-wsi.patch` | `91a080d4836447f22c392b9f97018c133809819d` | 2062 B | `e57018c66e6fd69e538b700757d943d84cedf3580e3b00bc878cbf8c8073e167` | maxjivi05 ⟨maxjividen@gmail.com⟩ |
| `0004-zink-recreate-every-sampler-view-surface-on-rebind.patch` | `3c386827c073c73ede2643b93066734bad477a0d` | 3540 B | `b15b2d32c1afaf9e6458ae1f4ce4d8f87a244f6eaaec37a5dbf91a0bcf284e11` | coffeemeist3r ⟨jordanyehle@gmail.com⟩ |
| `0006-zink-reclaim-freed-memory-while-the-client-is-idle.patch` | `34b23bd68d6e6f4bdca374b616cd47f727c8b29d` | 5467 B | `ef94de1fe87373d3c1ed3f7014fc44ce45f7a5508717eafb8d554927798cf82b` | (none in header) |
| `0007-zink-clear-batch-usage-of-freed-slab-entries.patch` | `d593aedf36ed38ecc3f38002aa49fdc291b4605c` | 2153 B | `a8094f55929dcb23c10ea1b9c5e818ad5d6934bf6ebaba389084cfe35a9f23e4` | (none in header) |
| `0007-zink-skip-pre-sync-barrier-for-foreign-queue-images.patch` | `2144a8defe41eb8004f186730df784f6451facb8` | 1572 B | `207197400abc95129b3217ed19771cab7abdf8b6c9faead01c5cf5e5f290e287` | (none in header) |
| `0008-zink-update-pipeline-when-only-vertex-input-changes.patch` | `915a26dce6fc1cdf120957095efc3c75e0f86814` | 2023 B | `ec352fc079352f5127709d2dfee2de0fa14b9825db67fc8193270cd99bb6c354` | Leon Seemann ⟨leon@seemann.nrw⟩ (upstream Mesa `6abefa5177`, MR !45132; DroidDeck backport) |
| `0009-zink-skip-dmabuf-implicit-sync-without-a-semaphore.patch` | `c2208c7d7541ddd07c4f30614d6b3a556322a4eb` | 2612 B | `f96975c9e80e015cfa8216fe4ce2615f397bfa7170ed55ad3908421ef996dee7` | The412Banner ⟨205237651+The412Banner@users.noreply.github.com⟩ |

`0003` additionally credits, in its commit message, Droid-Deck/Drivers
(`https://gitlab.com/droiddeck/Drivers`, `patches/scripts/linux_kgsl_wsi.py`) as the
origin of the WSI device-number change. `0004` names the bug reporter context (Steam web
helper on Pixel 10 Pro Fold) in its message; authorship as in the table.
