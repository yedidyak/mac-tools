# mac-tools

Three tiny native macOS menu-bar apps. No windows, no Dock icon, no dependencies.

| App | What it does |
|---|---|
| **[Disk Space Bar](apps/DiskSpaceBar)** | Shows free space on the system disk. Turns red and notifies below a configurable level (default 5%). |
| **[Memory Bar](apps/MemoryBar)** | Shows memory and swap use and warns *before* macOS starts killing apps. Names the biggest culprit and offers a one-click fix (always asks first). |
| **[Slot Bar](apps/SlotBar)** | Keeps several AI coding sessions (or people) on one Mac from running too many heavy jobs at once: large test suites, compiles, installs, simulators. A queue with a fixed number of slots; the menu bar shows slots **A**, **B**, ... coloured by status and who holds each. Includes the `slot` command-line tool. |

See the [gallery](gallery) for screenshots. Each app has its own README in [`apps/`](apps).

## Install (no build needed)

1. Download the zips from the [latest release](../../releases/latest) (or the `Actions` artifacts).
2. Unzip and drag the `.app` to `/Applications`.
3. The apps are not notarised, so the first time macOS blocks them: **right-click the app, choose Open, then Open again**. (Or: System Settings > Privacy & Security > "Open Anyway".)
4. Each app has a **Launch at Login** item in its menu.

Requires macOS 13 or later. Builds are universal (Apple Silicon and Intel).

## Build from source

Needs the Xcode command line tools (`xcode-select --install`).

```sh
scripts/build-all.sh                          # everything -> dist/*.app and dist/*.zip
scripts/build-app.sh MemoryBar "Memory Bar"   # one app
```

Tests: `cd apps/MemoryBar && swift test` (same for `DiskSpaceBar`).

## Slot Bar in 30 seconds

Open Slot Bar, then pick **Install command-line tool** from its menu (links `slot` into `~/.local/bin`; put that on your `PATH`).

```sh
slot acquire --session me --what "yarn install" --wait   # blocks until GRANTED slot=A
slot release me                                          # when finished
slot run --session me --what "jest" -- yarn jest         # acquire, run, always release
slot status                                              # holders and queue
slot add-slot | slot remove-slot | slot slots N          # 1-8 slots
slot prio me 10                                          # priority (higher first)
```

Leases expire on their own (default 45 min, `slot heartbeat` extends), a dead `--pid` frees its slot,
and new grants are held while disk is under 40 GiB or memory pressure has stayed high for 30 s.
The menu lets you force-release, boost or cancel queued jobs, add or remove slots, and pause granting.
State lives in `~/.slotd/`. Full details: [apps/SlotBar/README.md](apps/SlotBar/README.md).

## Releasing

Push a tag (`git tag v1.0.0 && git push --tags`). The workflow in `.github/workflows/release.yml` runs the tests,
builds the universal apps and attaches the zips to the release.

## License

MIT, see [LICENSE](LICENSE).
