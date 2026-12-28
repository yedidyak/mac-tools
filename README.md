<p align="center">
  <img src="design/readme/hero.png" width="100%" alt="mac-tools: Disk Space Bar, Memory Bar and Slot Bar, three tiny native apps for your Mac's menu bar">
</p>

<p align="center">
  <a href="../../releases/latest"><img src="https://img.shields.io/github/v/release/yedidyak/mac-tools?label=release&color=1f86ff" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-444" alt="macOS 13 or later">
  <img src="https://img.shields.io/badge/universal-Apple%20Silicon%20%2B%20Intel-444" alt="Universal: Apple Silicon and Intel">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-34d27b" alt="MIT license"></a>
</p>

<p align="center">No windows, no Dock icon, no dependencies.</p>

<table align="center">
  <tr>
    <td align="center" width="33%">
      <a href="#disk-space-bar"><img src="design/icons/DiskSpaceBar.svg" width="112" alt="Disk Space Bar icon"></a><br>
      <b>Disk Space Bar</b><br>
      Free disk space, always in view<br><br>
      <a href="../../releases/latest/download/Disk-Space-Bar.zip"><b>Download</b></a>
    </td>
    <td align="center" width="33%">
      <a href="#memory-bar"><img src="design/icons/MemoryBar.svg" width="112" alt="Memory Bar icon"></a><br>
      <b>Memory Bar</b><br>
      A warning before apps get killed<br><br>
      <a href="../../releases/latest/download/Memory-Bar.zip"><b>Download</b></a>
    </td>
    <td align="center" width="33%">
      <a href="#slot-bar"><img src="design/icons/SlotBar.svg" width="112" alt="Slot Bar icon"></a><br>
      <b>Slot Bar</b><br>
      A queue for heavy jobs<br><br>
      <a href="../../releases/latest/download/Slot-Bar.zip"><b>Download</b></a>
    </td>
  </tr>
</table>

## Disk Space Bar

<img src="gallery/disk-space-bar/menu.png" width="270" align="right" alt="Disk Space Bar menu showing free, used and total space">

Shows the free space on your system disk.

- 🔴 Turns red and notifies you when space runs low (5% by default, any level you like)
- Free, used and total capacity in the menu
- Updates every 20 seconds and after wake

[More about Disk Space Bar →](apps/DiskSpaceBar)

<br clear="both">

## Memory Bar

<img src="gallery/memory-bar/menu.png" width="330" align="right" alt="Memory Bar menu showing memory, swap, pressure and the biggest users">

Shows memory and swap use, and warns you *before* macOS starts killing apps.

- 🟠 Early warning when swap, one process or memory pressure starts climbing
- 🔴 Critical when memory is nearly gone
- Names the biggest culprit and offers a one-click fix
- Asks before it stops anything
- Optional: restarts watchman automatically when it passes a size you choose (15 GB by default)

[More about Memory Bar →](apps/MemoryBar)

<br clear="both">

## Slot Bar

Keeps several AI coding sessions (or people) on one Mac from running too many heavy jobs at once: large test suites,
compiles, installs, simulators. Each job waits its turn for one of a fixed number of slots.

<p align="center">
  <img src="design/readme/slots.png" width="100%" alt="Four sessions ask for a slot. Two run in slots A and B, and the other two wait in the queue.">
</p>

<img src="gallery/slot-bar/menu.png" width="400" align="right" alt="Slot Bar menu showing who holds each slot">

The menu bar shows one letter per slot:

| Colour | Slot is |
|---|---|
| 🟢 Green | free |
| 🔴 Red | in use |
| 🟠 Orange | about to expire |
| ⚪ Gray | paused |
| 🟣 Purple | being removed |

From the menu you can force-release a slot, boost or cancel queued jobs, add or remove slots, and pause granting.

<br clear="both">

### The `slot` command

Pick **Install command-line tool** from the menu. It links `slot` into `~/.local/bin`; put that on your `PATH`.

```sh
slot run --session me --what "jest" -- yarn jest         # wait for a slot, run, always release
slot acquire --session me --what "yarn install" --wait   # blocks until GRANTED slot=A
slot release me                                          # when finished
slot status                                              # holders and queue
```

<details>
<summary><b>More commands and rules</b></summary>

```sh
slot add-slot | slot remove-slot | slot slots N          # 1-8 slots
slot prio me 10                                          # priority (higher first)
```

- Leases expire on their own (45 min by default; `slot heartbeat` extends them), and a dead `--pid` frees its slot.
- New grants are held while free disk is under 40 GiB, or memory pressure has stayed high for 30 s.
- State lives in `~/.slotd/`.

</details>

[More about Slot Bar →](apps/SlotBar)

## Install

1. **Download** the apps above, or from the [latest release](../../releases/latest).
2. **Unzip** and drag each `.app` to `/Applications`.
3. **Right-click** the app, choose **Open**, then **Open** again. You only do this once: the apps are not notarised, so
   macOS blocks them the first time. (Or: System Settings > Privacy & Security > "Open Anyway".)
4. Turn on **Launch at Login** in the app's menu.

<details>
<summary><b>Build from source</b></summary>

Needs the Xcode command line tools (`xcode-select --install`).

```sh
scripts/build-all.sh                          # everything -> dist/*.app and dist/*.zip
scripts/build-app.sh MemoryBar "Memory Bar"   # one app
```

Tests: `cd apps/MemoryBar && swift test` (same for `DiskSpaceBar`).

The icons are in [`design/icons`](design/icons). `design/readme/make.py` redraws the images on this page.

</details>

<details>
<summary><b>Releasing</b></summary>

Push a tag (`git tag v1.2.3 && git push --tags`). The [release workflow](.github/workflows/release.yml) runs the tests,
builds the universal apps and attaches the zips to the release.

</details>

## License

MIT, see [LICENSE](LICENSE).
