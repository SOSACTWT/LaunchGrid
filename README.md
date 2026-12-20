# LaunchGrid

**English** · [Simplified Chinese](README.zh-CN.md)

LaunchGrid brings the classic Launchpad experience back to macOS. Browse apps in a full-screen grid, search by name, and restore your old folders and pages.

**[Download the latest LaunchGrid DMG](https://github.com/SOSACTWT/LaunchGrid/releases/download/v1.0.1/LaunchGrid-1.0.1-arm64-with-guide.dmg)** · [First launch guide (PDF)](output/pdf/LaunchGrid-First-Open.pdf) · [Release notes](https://github.com/SOSACTWT/LaunchGrid/releases/latest)

This download is for Macs with Apple silicon running macOS 13 or later.

## Install and open LaunchGrid

Open the disk image, drag **LaunchGrid** to **Applications**, then double-click it in that folder.

This release hasn’t been notarized by Apple. If macOS says it can’t verify LaunchGrid, click **Done**.

Continue only if you’re sure the download came from this project’s GitHub Releases page and hasn’t been modified.

1. Open the Apple menu and choose **System Settings** → **Privacy & Security**.
2. Scroll down to **Security**. Find the message about LaunchGrid and click **Open Anyway**. If you see **Open** first, click it to reveal **Open Anyway**.
3. Confirm that you want to open LaunchGrid and authenticate if prompted. You can usually double-click the app to open it from then on.

**Can’t find Open Anyway?** The button appears for about an hour after you try to open the app. Try opening LaunchGrid from Applications again, then return to Settings. [See Apple’s instructions](https://support.apple.com/guide/mac-help/mh40616/mac)

## Get started

1. Click the grid icon in the menu bar. Press the shortcut shown next to the first item to open or close the grid.
2. To use the Dock, drag LaunchGrid from Applications to the Dock. Click its icon once to show the grid and again to hide it.

LaunchGrid keeps running when you hide the grid. Use the menu bar icon to scan for apps, change the shortcut and gestures, restore a layout, or quit.

## Design

- LaunchGrid opens on **the display with the pointer**. It blurs the wallpaper without capturing your windows.
- Each page has **7 columns and 5 rows**, even inside folders. Icons scale to fit the display, and folders expand from their icons.
- **Pages move with your fingers.** The speed and distance of your swipe determine whether the next page slides into place or the current page snaps back. LaunchGrid respects the **Reduce motion** setting in macOS.

## Find and organize apps

| To | Do this |
| --- | --- |
| Find an app | Type part of its name, such as `saf` for Safari. Use the arrow keys or Tab to select a result, then press Return to open it. |
| Change pages | Swipe left or right with two fingers, use the scroll wheel, click a dot at the bottom of the screen, or press ⌘← or ⌘→. |
| Move an app | Drag it between two icons. Pause at the edge of the screen to change pages or at the right edge of the last page to create a new one. |
| Create a folder | Drag one app onto another. Click the folder name to rename it. |
| Move an app into or out of a folder | Hold the app over a folder until it opens, then drop it into place. Drag it outside the folder to move it back to the grid. |
| Add an app to the Dock | Drag its icon to the apps section of the Dock while the Dock is visible. |
| Cancel or undo a change | Press Esc to cancel a drag or go back one level. Press ⌘Z in the grid to undo up to 30 layout changes. |

**Deleting an app moves it to the Trash.** Hold down the Option key or click and hold an app icon. Click the delete button (×) if it appears. Command-Z only undoes layout changes. To recover the app, open the Trash in the Finder, select the app, then choose **File > Put Back**.

## Restore your Launchpad layout

If your Mac still has its Launchpad database, LaunchGrid can import a copy without changing the original.

1. Open the grid and press **Shift-Command-R** (⇧⌘R).
2. Review your pages, folders, and any apps LaunchGrid couldn’t match.
3. Confirm the import. LaunchGrid backs up your current layout before applying the new one.

LaunchGrid keeps the app order and page breaks inside folders. It skips missing apps, splits pages with more than 35 items, and adds new apps on separate pages.

To restore the last backup, click the grid icon in the menu bar and choose the item just below the one marked ⇧⌘R. LaunchGrid saves your layout (`layout.json`) and one backup (`layout-before-restore.json`) in `~/Library/Application Support/LaunchGrid/`.

## Keyboard shortcuts and four-finger gestures

Click the grid icon in the menu bar and choose the second item to turn on Command-Return and four-finger gestures together. Only one keyboard shortcut is active at a time.

| Menu status | How to show or hide the grid |
| --- | --- |
| Off (no checkmark) | Press **Control–Option–Space bar** (⌃⌥Space). |
| On (✓) | Press **Command-Return** (⌘↩). On a compatible trackpad, pinch with your thumb and three fingers to open the grid or spread them apart to close it. |
| Unavailable (–) | LaunchGrid couldn’t take over Command-Return. Check the first menu item for a fallback shortcut or click it to open the grid. |

LaunchGrid remembers your choice, even after a reinstall if your preferences are still on your Mac. With no saved preferences, it starts with this option off.

While LaunchGrid uses Command-Return, other apps may no longer respond to it. You can check the corresponding controls in **System Settings** on macOS 27.

- **Keyboard > Keyboard Shortcuts… > Spotlight > Show Apps** — If you’ve assigned Command-Return to Show Apps, the shortcut may appear turned off while LaunchGrid is running.
- **Trackpad > More Gestures** — On a compatible trackpad, LaunchGrid temporarily takes over the **Apps** (pinch) and **Show Desktop** (spread) gestures.

Turn the option off or quit LaunchGrid to restore the system controls. If LaunchGrid crashes or you force quit it, a helper restores them. If both processes stop at once, LaunchGrid retries when you reopen it during the same login session.

These controls use private macOS APIs and may stop working after a system update. LaunchGrid processes touches locally without saving or uploading them.

## Build from source

LaunchGrid uses Swift and AppKit with no third-party dependencies. In a macOS desktop session, run these commands from the project directory.

```sh
swift test
./build.sh
open dist/LaunchGrid.app
```

The build script uses ad hoc signing for local use. The app is not notarized.

## License

Copyright © 2026 [SOSACTWT](https://github.com/SOSACTWT). LaunchGrid is licensed under the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`).

You may use, modify, and redistribute LaunchGrid, including for a fee. If you distribute a modified version, you must license it under GPLv3. If you distribute binaries, you must make the corresponding source code available to recipients as the license requires.

The license grants no trademark rights in the LaunchGrid name, logo, or app icon.
