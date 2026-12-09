# Disk Space Bar

A tiny native macOS menu-bar app that displays free space on the system disk.

- Updates every 20 seconds and after wake
- Turns red and posts a macOS notification at a configurable free-space level (5% by default)
- Shows free, used, and total capacity in its menu
- Has no window or Dock icon
- Includes an optional **Launch at Login** toggle

Choose **Warning Level** from the app's menu to enter any threshold from 0–100%. The setting is saved between launches.
The app notifies once when space becomes low, then waits until free space recovers above the threshold before it can notify again.

## Build

Requires macOS 13 or later and the Xcode command-line tools.

```sh
chmod +x build-app.sh
./build-app.sh
open "dist/Disk Space Bar.app"
```

To keep it running after restarts, select **Launch at Login** from the app's menu.
