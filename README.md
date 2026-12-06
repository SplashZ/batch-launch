<div align="center">

# batch-launch

**One-click Windows batch app launcher — zero dependencies, drag-and-drop GUI, smart duplicate detection.**

[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D4?style=flat-square&logo=windows&logoColor=white)](https://github.com/SplashZ/batch-launch)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?style=flat-square&logo=powershell&logoColor=white)](https://github.com/SplashZ/batch-launch)
[![Dependencies](https://img.shields.io/badge/Dependencies-Zero-16A34A?style=flat-square)](https://github.com/SplashZ/batch-launch)
[![License: MIT](https://img.shields.io/badge/License-MIT-F59E0B?style=flat-square)](./LICENSE)

**English** · [简体中文](./README.zh-CN.md)

<br />

<img src="./assets/app-manager.png" alt="batch-launch GUI App Manager" width="820" />

*Built-in drag-and-drop GUI manager (`add-app.bat`) — drop `.exe` or `.lnk` files anywhere, reorder priority, toggle checkboxes, and auto-save to `apps.json`.*

</div>

---

## Why `batch-launch`?

Start your entire daily Windows workspace (IDE, browser, terminal, chat, notes) with a **single double-click**—without installing Python, Node.js, or heavy background launchers.

- **Zero Dependencies**: Powered purely by native Windows PowerShell 5.1+ & WinForms. Download, unzip, and run immediately.
- **Drag-and-Drop GUI Manager**: Drop one or multiple `.exe` / `.lnk` files onto `add-app.bat` (or continuously into the open window). Includes **Undo (`Ctrl+Z`)**, bulk delete, priority reordering, inline enable/disable, rename, and Explorer file lookup.
- **Smart Shortcut (`.lnk`) Resolution**: Plain shortcuts automatically resolve to their real `.exe` path (so deleting desktop icons won't break your list). Shortcuts with launch flags (e.g. Electron/Squirrel `Update.exe --processStart ...` or browser profiles) preserve the `.lnk` and infer the true process name.
- **No Duplicate Launches**: Automatically checks running processes in the current session and skips already-open apps without wasting delay time. A built-in mutex also prevents accidental concurrent double-clicks.
- **Staggered Startup & Clean Exit**: Configurable global and per-app launch delays keep CPU spikes under control. Automatically counts down and closes when everything succeeds, or pauses with clear diagnostics on error.
- **Daily Log Rotation**: Writes timestamped logs to `logs/launch-YYYY-MM-DD.log` and automatically cleans up expired files.

---

## See It in Action

### 1. Manage Apps Visually (`add-app.bat`)

Double-click `add-app.bat` to open the graphical app manager (see screenshot above):
- **Batch & Continuous Drag-and-Drop (Recommended)**: Drag one or multiple `.exe` / `.lnk` files anywhere onto the window, or drop them directly onto `add-app.bat` to launch and import immediately.
- **Effortless Organization**: Toggle checkboxes to enable/disable apps, reorder startup sequence (`↑` / `↓`), press `Delete` to remove, **`Ctrl+Z`** to undo, right-click to rename or locate in Explorer. Every change auto-saves to `apps.json`.
- **File Picker or Manual JSON**: Click **`+ Browse...`** to multi-select files, or edit `apps.json` directly in your favorite editor.

### 2. One-Click Batch Launch (`launch.bat`)

Double-click `launch.bat` (or your desktop shortcut) to launch all enabled apps in order:

<div align="center">
  <img src="./assets/batch-launch.png" alt="batch-launch One-Click Batch Launch Console Output" width="760" />
</div>

- Checks each enabled entry sequentially and **skips already-running apps** (e.g., `Google Chrome`) with zero wasted wait time.
- Applies configured launch delays only between apps that are actually started.
- Auto-closes after countdown on success; highlights errors and pauses for confirmation if a file is missing, `apps.json` has invalid syntax, or an app fails to launch.

### 3. Create a Desktop Shortcut (Optional)

Double-click `create-shortcut.bat` and enter a name to place a ready-to-use launcher icon directly on your Desktop pointing to `launch.bat`.

---

## Quick Start

1. **Download** or clone this repository:
   ```powershell
   git clone https://github.com/SplashZ/batch-launch.git
   ```
2. **Add your daily apps**: Double-click `add-app.bat` and drag your `.exe` / `.lnk` icons into the window.
3. **Launch everything**: Double-click `launch.bat` (or run `create-shortcut.bat` once to put a shortcut on your Desktop).

---

## Configuration (`apps.json`)

All GUI actions automatically maintain `apps.json`, and you can also customize advanced options manually.

<details>
<summary><strong>View example <code>apps.json</code></strong></summary>

```json
{
  "settings": {
    "defaultDelaySeconds": 1.5,
    "autoCloseSeconds": 3,
    "logRetentionDays": 30
  },
  "apps": [
    {
      "name": "Visual Studio Code",
      "path": "%LOCALAPPDATA%\\Programs\\Microsoft VS Code\\Code.exe",
      "enabled": true,
      "processName": "Code"
    },
    {
      "name": "Google Chrome",
      "path": "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
      "enabled": true,
      "processName": "chrome",
      "delaySeconds": 2
    },
    {
      "name": "Notepad (Optional)",
      "path": "C:\\Windows\\System32\\notepad.exe",
      "enabled": false,
      "processName": "notepad"
    }
  ]
}
```

</details>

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

---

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
├── assets/               # Product screenshots for documentation
├── logs/                 # Daily launch logs (auto-generated at runtime)
├── LICENSE               # MIT License
├── README.md             # English documentation (default)
└── README.zh-CN.md       # Simplified Chinese documentation
```

## License

This project is licensed under the [MIT License](./LICENSE).
