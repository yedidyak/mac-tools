# Memory Bar

A tiny native macOS menu-bar app, a sibling of Disk Space Bar, that shows memory and swap use and warns *before* macOS starts killing apps.

- Menu bar shows `Mem 62%`, plus `· Swap 3.1G` once swap passes 512 MB. Updates every 10 seconds and after wake.
- **Orange (early warning)** and a notification when any of these happens:
  - one process reaches 10 GB (the 2026-11-09 crash was `fseventsd` at 32 GB while macOS still said "normal")
  - swap reaches 6 GB, or grows 2 GB within 5 minutes
  - available memory falls to 25%, or macOS reports pressure "warning"
- **Red** when macOS reports pressure "critical", available memory is ≤10%, or swap reaches twice the warning level.
- Every warning names the biggest culprit and offers a **Fix** button, in the notification and in the menu:
  - `fseventsd` / Spotlight → restart it (macOS password prompt; macOS restarts it at once)
  - Gradle / Kotlin daemons → stop them all (a running build fails)
  - watchman → restart it (restarts on next use)
  - Chrome or any other app → quit it normally (it asks to save)
  - Android emulator → stop it; iOS simulators → `xcrun simctl shutdown all`
  - other processes you own → stop the largest one; system processes → open Activity Monitor
- Click any line under **Biggest users** to get the fix for that process group.
- Anything that stops a process asks for confirmation first. Nothing is ever fixed automatically.
- Turns on **Launch at Login** on first run; toggle it from the menu.

Choose **Warning Levels…** from the menu to change the three thresholds.

`"/Applications/Memory Bar.app/Contents/MacOS/MemoryBar" --dump` prints the current readings in a terminal.

## Build

Requires macOS 13 or later and the Xcode command-line tools.

```sh
./build-app.sh
open "dist/Memory Bar.app"
```

`swift test` runs the assessment tests.
