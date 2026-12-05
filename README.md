# Window Layouts

A free, standalone macOS menu bar app for arranging windows and recalling multi-app workspaces. Requires macOS 13 or later. Layouts stay on your Mac.

## Use it

1. Open **Window Layouts**. Click **Open Accessibility Settings…** and enable **Window Layouts** in **System Settings → Privacy & Security → Accessibility**. If the app is missing, use the + button to add it from its installed location.
2. Focus a window. Click the split-rectangle icon in the menu bar to snap it to a half, quarter or third, maximize or center it, move it to another display, or restore its last position. **Choose Grid Region…** lets you drag across a 6 × 4 grid for custom placement.
3. Arrange the windows you want to reuse, then choose **Save Current Layout…**. Select the windows to include and give the layout a name. Click its name under **Workspace Layouts** to apply it again. Under **Manage Layouts** you can update, rename or delete it.

| Hold Control + Option + Command, then press | Action |
| --- | --- |
| ← or → | Left half or right half |
| ↑ or ↓ | Top half or bottom half |
| G | Choose a grid region |
| Space | Open the menu, including saved layouts |

Press a perpendicular arrow while holding the modifiers to snap into a corner. For example, press **←** then **↓** for the bottom-left quarter. The menu offers direct placement in any half as well as **Maximize** and **Restore**.

A shortcut already claimed by another app may be unavailable. The menu shows the registered shortcuts. The window layout guide is available from the menu or by opening the app again in Finder.

**Arrange All Windows Evenly** tiles the current desktop in one click. Each display divides its usable area among its visible, resizable windows. Minimized and full-screen windows are excluded. Some apps enforce a minimum size and may overlap their tile.

## Clipboard history

While Window Layouts is running, copied text and pictures are saved locally. Press **Command + Shift + V** to open the most recent 50 items, newest first. Use the arrow keys and Return, or double-click an item. With Accessibility enabled, the selection pastes into the app you were using. Otherwise press Command + V to paste it. The menu also opens the history if another app has claimed the shortcut.

To clip part of your screen directly to history, press **Control + Shift + Command + 4** and drag over the area. The copied picture appears with a thumbnail.

History survives restarts. Full-size images and text stay in the app’s Clipboard folder under Application Support. **Clear History…** removes the saved entries. Clipboard items marked concealed or transient by the source app are skipped. If macOS asks about reading the clipboard, allow ongoing access for background recording.

## Accessibility after updating from 1.1

The old locally signed build was identified by a hash that changed with each build. Version 1.2 uses an Apple Development signing identity across updates. If the previous grant is stale, remove the old Window Layouts entry in Accessibility settings and use **+** to select the installed app in your user Applications folder. Reopen it if macOS requests a restart. Window commands check access silently. **Enable Accessibility…** opens permission setup on request.

## How layouts work

Window Layouts saves the selected windows’ app IDs, titles, order within each app, display IDs and relative frames in a JSON file in the user’s Application Support folder. It uses macOS Accessibility to move and resize windows. The app matches open windows by title first, then by order within the same app. Reopen the apps and documents you want before applying a layout. Capture and restore work with visible, movable, resizable standard windows on the current desktop. Unavailable windows are skipped and the result is reported.

Saved positions adapt to display size and the space left by the Dock and menu bar. If a saved display is disconnected, its windows go to the primary display. When an app’s window size limits prevent an individual snap, Window Layouts reports the issue and attempts to restore the original frame. The single-window Restore command remembers the last change made by Window Layouts in this session.

## Build and check

With Xcode Command Line Tools and an Apple Development signing identity installed, run:

```sh
./build.sh
"build/Window Layouts.app/Contents/MacOS/WindowLayouts" --self-test
```

With Accessibility granted to the installed app, use `--live-test` on the executable inside that bundle to check snap positions, keyboard snap transitions, and resize rollback on disposable windows.

Use the same signing identity for updates. Set `WINDOW_LAYOUTS_SIGN_IDENTITY` to select a particular certificate when needed. The build produces a signed app and a ZIP for the build Mac’s architecture in `build/`. Unzip it in your Applications folder for a stable installation. The code uses Apple's system frameworks and builds without downloading dependencies.
