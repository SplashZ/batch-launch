<div align="center">

# 日常应用批量启动助手（batch-launch）

**Windows 一键批量启动日常工作流 —— 零外部依赖、图形化拖拽管理、智能防重复启动。**

[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D4?style=flat-square&logo=windows&logoColor=white)](https://github.com/SplashZ/batch-launch)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?style=flat-square&logo=powershell&logoColor=white)](https://github.com/SplashZ/batch-launch)
[![Dependencies](https://img.shields.io/badge/Dependencies-Zero-16A34A?style=flat-square)](https://github.com/SplashZ/batch-launch)
[![License: MIT](https://img.shields.io/badge/License-MIT-F59E0B?style=flat-square)](./LICENSE)

[English](./README.md) · **简体中文**

<br />

<img src="./assets/app-manager.png" alt="batch-launch 图形化应用管理窗口" width="820" />

*内置图形化拖拽管理窗口（`add-app.bat`）—— 将 `.exe` 或 `.lnk` 拖入窗口任意位置即可添加，支持排序、勾选启停与实时自动保存。*

</div>

---

## 核心特性

每天开机或切换工作状态时，**双击一次即可按序拉起全套常用软件**（编辑器、浏览器、终端、聊天与笔记工具），无需安装 Python、Node.js 或常驻后台的启动器。

- **零依赖开箱即用**：基于 Windows 原生 PowerShell 5.1+ 与 WinForms 构建，下载解压即可直接运行。
- **图形化拖拽管理**：双击 `add-app.bat` 即可连续/批量拖入 `.exe` 或 `.lnk` 快捷方式；支持 **撤销（`Ctrl+Z`）**、选中删除（`Delete`）、调整启动顺序、勾选启用/禁用、右键重命名与定位原文件，改动实时保存至 `apps.json`。
- **智能快捷方式解析**：无额外启动参数的 `.lnk` 自动解析并保存真实 `.exe` 路径（后续清理桌面图标也不失效）；带启动参数（如 Squirrel/Electron 的 `Update.exe --processStart ...` 或浏览器多配置参数）则保留 `.lnk` 并自动提取真实进程名。
- **防重复启动 & 防重入锁**：自动检测当前用户会话中已在运行的进程并直接跳过，不浪费等待时间；内置全局互斥锁，避免手快连点导致重复并发启动。
- **顺序延迟 & 智能退出**：可配置全局及单应用启动间隔，避免同时冷启动卡顿；全部成功后自动倒计时关闭窗口，遇到文件缺失或配置错误则高亮报错并暂停确认。
- **本地日志轮转**：每次运行结果自动写入 `logs/launch-YYYY-MM-DD.log`，超期日志自动清理。

---

## 效果预览与使用流程

### 1. 添加与管理日常应用（`add-app.bat`）

双击 `add-app.bat` 打开图形化应用管理窗口（如顶部主图所示，仅支持 `.exe` 或 `.lnk` 快捷方式）：
- **连续/批量拖拽（最省事）**：把一个或多个 `.exe` / `.lnk` 直接拖进窗口任意位置即可添加，支持分批多次连续拖入，也支持直接拖到 `add-app.bat` 图标上打开窗口并导入；
- **随时清除与管理**：拖错了可在窗口中直接选中按 `Delete` 删除、点击 **撤销（`Ctrl+Z`）** 恢复上一步或 **清空全部**；还支持勾选启用/禁用、上下调整启动顺序、右键重命名和定位原文件；
- **弹窗选择 / 手动编辑**：也可点击窗口内的「`+ 浏览添加...`」多选文件，或直接用文本编辑器手动编辑 `apps.json`。

### 2. 一键批量启动（`launch.bat`）

双击 `launch.bat`（或刚创建的桌面快捷方式），按配置顺序启动所有已启用应用：

<div align="center">
  <img src="./assets/batch-launch.png" alt="batch-launch 一键批量启动运行效果" width="760" />
</div>

- 按 `apps.json` 顺序逐个检查进程，**已在运行的应用（如上图 `Google Chrome`）自动跳过且不空等**；
- 仅在相邻两个实际启动的应用之间执行间隔等待；
- 全部成功（含正常跳过）后按配置倒计时自动关闭窗口；若出现文件不存在、JSON 语法错误或启动失败，则高亮报错并暂停等待按键确认。

### 3. 创建桌面快捷方式（可选）

按需双击运行 `create-shortcut.bat`，输入快捷方式名称（默认 `一键启动日常应用`），即可在桌面生成指向 `launch.bat` 的启动图标。

---

## 快速开始

1. **下载或克隆仓库**：
   ```powershell
   git clone https://github.com/SplashZ/batch-launch.git
   ```
2. **添加应用**：双击 `add-app.bat`，把常用的 `.exe` 或桌面快捷方式拖进窗口。
3. **一键启动**：双击 `launch.bat`（或运行一次 `create-shortcut.bat` 将启动图标放到桌面）。

---

## 配置说明（`apps.json`）

所有图形化界面操作都会自动同步到 `apps.json`，也可以按需手动编辑高级参数。

<details>
<summary><strong>点击查看 <code>apps.json</code> 配置示例</strong></summary>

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

### 全局设置 `settings`

| 字段 | 类型 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `defaultDelaySeconds` | number | `1.5` | 两个实际启动的应用之间的默认间隔秒数 |
| `autoCloseSeconds` | number | `3` | 全部成功后的自动关闭倒计时（秒） |
| `logRetentionDays` | number | `30` | 日志保留天数，超期自动清理（设为 `0` 则不清理） |

### 应用项 `apps[]`

| 字段 | 必填 | 类型 | 默认值 | 说明 |
| --- | --- | --- | --- | --- |
| `name` | 否 | string | 文件名 | 显示名称 |
| `path` | 是 | string | - | `.exe` 或 `.lnk` 路径；支持 `%LOCALAPPDATA%` 等环境变量，支持 `/` 或 `\\` |
| `enabled` | 否 | boolean | `true` | 设为 `false` 可临时禁用而不必删除 |
| `processName` | 否 | string / string[] | 自动推导 | 用于防重复启动的进程名（不含 `.exe`，可写多个候选名） |
| `delaySeconds` | 否 | number | 跟随全局 | 该应用启动后，等待多少秒再启动下一个应用 |
| `allowDuplicate` | 否 | boolean | `false` | 设为 `true` 时跳过进程检测，每次都强制启动 |

---

## 目录结构

```text
batch-launch/
├── launch.bat            # 一键批量启动入口
├── add-app.bat           # 图形化拖拽管理应用入口
├── create-shortcut.bat   # 按需生成桌面快捷方式
├── apps.json             # 应用启动配置清单（仓库内为默认空模板）
├── scripts/              # PowerShell 核心脚本
│   ├── common.ps1
│   ├── launch.ps1
│   ├── add-app.ps1
│   └── create-shortcut.ps1
├── assets/               # README 产品截图资源
├── logs/                 # 运行日志目录（首次运行后自动生成）
├── LICENSE               # MIT 开源协议
├── README.md             # 英文说明文档
└── README.zh-CN.md       # 中文说明文档
```

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源，你可以自由使用、修改和分发。
