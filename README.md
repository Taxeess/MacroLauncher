# MacroLauncher

**A lightweight Windows launcher for your AutoHotkey and executable macros.**

MacroLauncher keeps your macros organized in one place, gives each one an optional hotkey, and shows active macros in a compact always-on-top overlay.

<div align="center">

[![Windows](https://img.shields.io/badge/platform-Windows-0078D4?style=for-the-badge&logo=windows&logoColor=white)](#requirements)
[![AutoHotkey v2](https://img.shields.io/badge/AutoHotkey-v2-334E68?style=for-the-badge)](https://www.autohotkey.com/)
[![GitHub stars](https://img.shields.io/github/stars/Taxeess/MacroLauncher?style=for-the-badge)](https://github.com/Taxeess/MacroLauncher/stargazers)

</div>

## Why MacroLauncher?

- Run `.ahk` scripts or `.exe` applications from a single window.
- Toggle a macro once or hold a key while it runs.
- Rename macros for display without renaming their files.
- View and edit macro files directly inside the launcher.
- Monitor active macros, runtime, and recent activity.
- Stop every running macro instantly with a panic hotkey.
- Use a movable, resizable, always-on-top overlay in games or full-screen apps.

## Requirements

- Windows
- [AutoHotkey v2](https://www.autohotkey.com/) — required to run `.ahk` macro files
- No AutoHotkey installation is required for `.exe` macro files

## Quick start

1. Install AutoHotkey v2.
2. Download or clone this repository.
3. Run `MacroLauncher.ahk`.
4. Use **Open folder** in the launcher to open the `macros` directory.
5. Add `.ahk` scripts or `.exe` files to that directory.
6. Relaunch MacroLauncher or use **Refresh** if the macro list does not update.

The launcher creates the `macros` folder automatically beside `MacroLauncher.ahk`.

```text
MacroLauncher/
├── MacroLauncher.ahk
├── launcher.ini
├── macros/
│   ├── Example.ahk
│   └── Utility.exe
└── icons/
```

> `launcher.ini` is created automatically when the launcher first runs. It stores hotkeys, display names, theme settings, and overlay position.

## Using macros

| Action | Result |
| --- | --- |
| Click a macro row | Toggle the macro on or off |
| Click or right-click the key area | Configure a hotkey |
| Hover and select the pencil | Change the display name |
| Hover and select `</>` | Open the built-in code editor |
| Use the panic hotkey | Stop all running macros |

### Hotkey modes

- **Toggle** — press once to start the macro, press again to stop it.
- **Hold** — the macro runs only while the configured key is held.
- Mouse buttons can also be assigned when the hotkey capture dialog asks for a key.
- A key cannot be assigned to more than one macro.

The default panic hotkey is **Ctrl + Alt + End**. You can change or disable it from the launcher settings.

## Overlay

The overlay displays the active macros and how long each one has been running.

Use **Move / resize** to:

- drag the overlay to a new position;
- resize it;
- change its scale;
- or close overlay edit mode.

Enable or disable the overlay and its popups from the launcher settings. Overlay settings are saved in `launcher.ini`.

## Built-in editor

When a macro is open in the built-in editor:

- edits show an unsaved indicator;
- press **Ctrl+S** or select **Save** to save;
- saving a running macro stops it and starts the updated version automatically;
- closing with unsaved changes asks whether to save before closing.

## Settings and updates

MacroLauncher stores data locally in `launcher.ini`, including:

- macro display names;
- toggle and hold hotkeys;
- panic hotkey;
- accent color;
- overlay position, scale, and visibility;
- popup and overlay preferences.

The **Updates** page checks this repository for a newer commit and can download and install the update. Git folder users should use GitHub Desktop or `git pull` instead of the built-in updater.

## Troubleshooting

**An `.ahk` macro will not start**

- Confirm that AutoHotkey v2 is installed.
- Make sure the macro file is in the `macros` folder.
- Use the built-in editor to check for script errors.

**A macro hotkey does not work**

- Check whether it is already assigned to another macro.
- Confirm that the hotkey mode is set to **Toggle** or **Hold**.
- Try a different key combination.

**No macros appear in the launcher**

- Confirm that files have `.ahk` or `.exe` extensions.
- Use **Open folder**, place a macro in `macros`, then refresh the launcher.

**A macro cannot stop itself or is left running**

- Use the panic hotkey to stop all running macros.
- The launcher may also stop processes that it started automatically if they are closed from outside the app.

## Project files

| File | Purpose |
| --- | --- |
| `MacroLauncher.ahk` | Main application |
| `launcher.ini` | User settings and bindings |
| `macros/` | Macro scripts and executables |
| `icons/` | Application and tray icons |

## Contributing

Issues and pull requests are welcome. For changes or bug reports, include:

- your Windows version;
- whether you run from source or a packaged build;
- steps to reproduce the issue;
- relevant launcher or macro error messages.
