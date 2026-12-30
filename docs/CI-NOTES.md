# Rootfs workflow notes — runner choice, timeouts, concurrency

Scope: the ArchBox-rootfs repo workflow `build-rootfs.yml` (already
dispatchable with a runner choice). This module is staging only — apply
the snippets below in that repo; nothing here runs the workflow.

## Runner choices

| Choice | Runner | Use when |
| --- | --- | --- |
| `arm24` | `ubuntu-24.04-arm` (native aarch64) | **Default / first choice.** `pacstrap` and package scriptlets run at native speed — normally minutes, not tens of minutes. No QEMU translation surprises. |
| `arm22` | `ubuntu-22.04-arm` (native aarch64) | Fallback when `arm24` is unavailable/queued but a native build is still wanted. Older Ubuntu image — assume nothing 24.04-specific in build scripts. |
| `x86-qemu` | `ubuntu-24.04` + QEMU (`linux/arm64` container / qemu-user) | x86 pool is larger, so pickup is *usually* immediate — but every aarch64 binary is emulated, so the build inside is several times slower and less predictable (CPU-bound scriptlets, possible QEMU/binfmt quirks). Use to unblock a stuck queue, or for quick workflow-plumbing smoke tests where wall-clock cost is acceptable. |
| `x86-qemu22` | `ubuntu-22.04` + QEMU | Last-resort fallback. Same emulation cost as `x86-qemu`, on the older image. |

Rule of thumb: **dispatch `arm24` first; switch to `x86-qemu` only if
the ARM queue is the bottleneck and you accept a slow in-container build.**

### Queue behaviour observed 2026-12-30

During a GitHub Actions degradation incident, **both** an ARM-native and
an x86-qemu run stayed queued for **>10 minutes**. So "immediate pickup"
for x86-qemu is typical, not guaranteed — during a platform-wide
incident every pool stalls. In that case: check
<https://www.githubstatus.com/>, don't pile up duplicate dispatches
(extend the wait instead of re-dispatching), and cancel/re-dispatch a
single run once the incident clears.

## Timeout (recommended change)

The GitHub-hosted default is 360 minutes (6 h) — a hung `pacstrap` or a
wedged QEMU would burn a runner for hours before failing. Cap the job at
**180 minutes**: generous headroom for a slow emulated build on
`x86-qemu`, while still killing a genuinely hung job. (This bounds job
*execution* once picked up; queue waiting time is separate — see above.)

Add to the existing job in `build-rootfs.yml`:

```yaml
jobs:
  build-rootfs:            # existing job id in the repo
    runs-on: ${{ inputs.runner }}   # unchanged
    timeout-minutes: 180
```

## Concurrency (recommended change)

Two dispatches in quick succession (e.g. a retry after a presumed loss)
can race on the same release tag/assets. Serialize rootfs builds with a
concurrency group; `cancel-in-progress: false` means a second dispatch
**queues** instead of cancelling a build that is already publishing a
release halfway.

Add at workflow top level (or on the job):

```yaml
concurrency:
  group: rootfs-build
  cancel-in-progress: false
```

Trade-off: queued runs pile up rather than replace each other — check
the Actions tab before dispatching instead of firing retries blindly.

## Release tag uniqueness (already fine — keep it)

Tags already embed **datetime + runner** (e.g. derived from the dispatch
time and the chosen runner), so two legitimate builds don't collide on
one tag. Keep that format unchanged when adding the snippets above; the
concurrency group is a second line of defence, not a replacement.
Do not downgrade the tag to date-only precision.

## Maintainer checklist for `build-rootfs.yml`

1. Add `timeout-minutes: 180` to the job.
2. Add the `concurrency:` block above.
3. Leave `runs-on` choices and the datetime+runner tag format as-is.
