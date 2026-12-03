# 日常应用批量启动助手（batch-launch）

[English](./README.md) | **简体中文**

基于 Windows 原生 PowerShell（零外部依赖）的日常应用一键批量启动工具，支持防重复启动、顺序延迟、拖拽管理应用与本地日志记录。

## 快速开始

### 1. 添加与管理日常应用
双击 `add-app.bat` 打开图形化应用管理窗口（仅支持 `.exe` 或 `.lnk` 快捷方式）：
- **连续/批量拖拽（最省事）**：把一个或多个 `.exe` / `.lnk` 直接拖进窗口任意位置即可添加，支持分批多次连续拖入，也支持直接拖到 `add-app.bat` 图标上打开窗口并导入；
- **随时清除与管理**：拖错了可在窗口中直接选中按 `Delete` 删除、点击 **撤销（`Ctrl+Z`）** 恢复上一步或 **清空全部**；还支持勾选启用/禁用、上下调整启动顺序、右键重命名和定位原文件；所有改动实时自动保存至 `apps.json`；
- **弹窗选择 / 手动编辑**：也可点击窗口内的「`+ 浏览添加...`」多选文件，或直接用文本编辑器手动编辑 `apps.json`。

> **快捷方式解析规则**：拖入 `.lnk` 时，如果快捷方式不带额外启动参数，会自动解析并保存真实 `.exe` 路径（后续清理桌面图标也不会失效）；若带启动参数（如 Squirrel/Electron 应用的 `Update.exe --processStart ...`），则保留 `.lnk` 路径并自动提取真实进程名。

### 2. 创建桌面快捷方式（可选）
按需双击运行 `create-shortcut.bat`，输入快捷方式名称（默认 `一键启动日常应用`），即可在桌面生成指向 `launch.bat` 的启动图标。

### 3. 一键启动
双击 `launch.bat`（或刚创建的桌面快捷方式）：
- 按 `apps.json` 顺序逐个检查进程，已在运行的应用自动跳过且不空等；
- 全部成功（含正常跳过）后按配置倒计时自动关闭窗口；
- 若出现文件不存在、JSON 语法错误或启动失败，则高亮报错并暂停等待按键确认；
- 每次运行结果自动写入 `logs/launch-YYYY-MM-DD.log`。

---

## 配置说明（`apps.json`）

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
├── logs/                 # 运行日志目录（首次运行后自动生成）
├── LICENSE               # MIT 开源协议
├── README.md             # 英文说明文档
└── README.zh-CN.md       # 中文说明文档
```

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源，你可以自由使用、修改和分发。
