# batch-launch

**English** | [简体中文](./README.zh-CN.md)

A lightweight, zero-dependency Windows one-click batch application launcher powered by native PowerShell. Supports duplicate-process detection, sequential launch delays, a drag-and-drop GUI app manager, and local log rotation.

## Quick Start

### 1. Add & Manage Daily Apps
Double-click `add-app.bat` to open the graphical app manager (supports `.exe` executables and `.lnk` shortcuts):
- **Batch & Continuous Drag-and-Drop (Recommended)**: Drag one or multiple `.exe` / `.lnk` files anywhere onto the window to add them. You can keep dropping files from different folders without closing the window, or drag files directly onto `add-app.bat` to launch the window and import them automatically.
- **Easy Cleanup & Organization**: Made a mistake? Select item(s) and press `Delete`, click **Undo (`Ctrl+Z`)** to revert the last action, or click **Clear All**. You can also toggle checkboxes to enable/disable apps, reorder launch priority, rename display names, and locate target files in Explorer. All changes auto-save to `apps.json`.
- **File Picker / Manual Editing**: Click **`+ Browse...`** inside the window to multi-select files, or edit `apps.json` manually using any text editor.

> **Shortcut (`.lnk`) Resolution**: When adding a `.lnk` shortcut without extra launch arguments, `batch-launch` resolves and stores the real target `.exe` path so removing the desktop shortcut later will not break your config. If the shortcut includes launch arguments (such as Squirrel/Electron `Update.exe --processStart ...` or browser profile flags), it preserves the `.lnk` path and automatically infers the real process name.

### 2. Create a Desktop Shortcut (Optional)
Double-click `create-shortcut.bat` and enter a shortcut name to create a desktop launcher icon pointing to `launch.bat`.

### 3. One-Click Batch Launch
Double-click `launch.bat` (or the desktop shortcut you created):
- Checks each enabled app in `apps.json` in order and automatically skips apps that are already running without wasting delay time.
- Automatically counts down and closes the window once all apps succeed (including normal skips).
- Highlights errors and pauses for confirmation if a file is missing, `apps.json` has invalid JSON syntax, or an app fails to start.
- Writes daily execution logs to `logs/launch-YYYY-MM-DD.log`.

---

## Configuration (`apps.json`)

### Global Settings (`settings`)
| Field | Type | Default | Description |
| --- | --- | --- | --- |
| `defaultDelaySeconds` | number | `1.5` | Default delay (in seconds) between two apps that are actually launched |
| `autoCloseSeconds` | number | `3` | Auto-close countdown (in seconds) after a successful run |
| `logRetentionDays` | number | `30` | Days to retain log files before auto-cleanup (`0` disables cleanup) |

### App Entries (`apps[]`)
| Field | Required | Type | Default | Description |
| --- | --- | --- | --- | --- |
| `name` | No | string | File name | Display name shown in the UI and logs |
| `path` | Yes | string | - | Path to `.exe` or `.lnk`; supports environment variables like `%LOCALAPPDATA%` and `/` or `\\` |
| `enabled` | No | boolean | `true` | Set to `false` to temporarily disable an entry without deleting it |
| `processName` | No | string / string[] | Auto-inferred | Process name(s) (without `.exe`) used to prevent duplicate launches |
| `delaySeconds` | No | number | Global default | Custom delay (in seconds) after launching this app before starting the next one |
| `allowDuplicate` | No | boolean | `false` | Set to `true` to skip process checks and always launch a new instance |

## Project Structure

```text
batch-launch/
├── launch.bat            # One-click batch launcher entry point
├── add-app.bat           # Drag-and-drop GUI app manager entry point
├── create-shortcut.bat   # Desktop shortcut generator
├── apps.json             # App launch configuration (default empty template in repo)
├── scripts/              # Core PowerShell scripts
│   ├── common.ps1
│   ├── launch.ps1
│   ├── add-app.ps1
│   └── create-shortcut.ps1
├── logs/                 # Daily launch logs (auto-generated at runtime)
├── LICENSE               # MIT License
├── README.md             # English documentation (default)
└── README.zh-CN.md       # Simplified Chinese documentation
```

## License

This project is licensed under the [MIT License](./LICENSE).
