# AI Watch Notify

> **Windows 零依赖 · 多 AI 智能体手表通知套件**  
> 让 **Claude Code、Codex Desktop、Antigravity、Cursor、Windsurf、Gemini CLI** 等 AI 编程助手在完成任务、报错或等待你授权/选择时，秒级推送到手机并转发至 **Garmin / Apple Watch** 手表震动提醒。

![Platform](https://img.shields.io/badge/Platform-Windows%20PowerShell%205.1%2B-0078D6)
![Dependencies](https://img.shields.io/badge/Dependencies-Zero-brightgreen)
![License](https://img.shields.io/badge/License-MIT-blue)

---

## 为什么做这个项目？

用 AI 编程助手跑长任务时，经常遇到 4 个真实痛点：
1. **离开工位就错过进度**：AI 已经做完或卡在“等你确认权限/做选择”，人不在电脑前白等半小时。
2. **普通工具调用震到烦**：读文件、搜代码、改代码全发通知，手表变成“震动马达”。
3. **切换 API 中转商后 Hook 丢失**：很多 API 切换工具会整文件覆写 `~/.claude/settings.json` 或 `~/.codex/config.toml`，导致原本配好的通知静默失效。
4. **Windows 环境折腾成本高**：社区大多数通知脚本面向 macOS/Linux，或需要额外装 Node / Python / Docker。

**AI Watch Notify** 针对这些问题给出了一套 **纯 PowerShell 5.1+ 零依赖** 方案：
- **只通知关键节点**：任务完成、任务失败/超时、请求授权、需要选择/输入；屏蔽所有普通工具调用。
- **系统级托管防覆写**：Claude Code 与 Codex Desktop 采用 Windows 官方托管路径分离，API 切换工具怎么改用户配置都不会丢通知。
- **手表小屏优先**：零模型 Token 本地提取任务目标，状态置顶、时间与耗时合并，抬腕一眼看懂。
- **5 大推送通道随心切**：内置 **Bark**（iPhone 免费无限条数，`timeSensitive` 秒达）、**PushPlus**（微信服务号）、**ntfy**（iOS/安卓跨平台开源）、**Pushover** 与 **自定义 Webhook**。
- **12+ 智能体目录一键接入**：控制台按编号一键备份并安全合并 Hook，绝不覆盖用户原有配置。

---

## 通知链路与手表效果

```text
AI 智能体 (Claude Code / Codex / Antigravity / Cursor / ...)
    ↓ 关键生命周期 Hook（不消耗额外模型 Token）
PowerShell 共享内核（自动脱敏 + 手表短目标 + 去重 + 安静时段）
    ↓
Bark / PushPlus(微信) / ntfy / Pushover / Webhook
    ↓
手机推送 → Garmin Connect / Apple Watch 智能通知震动
```

手表端显示效果示例（三段式标题：`[智能体代号] 项目名 · 状态`，iPhone Bark 同时展示对应智能体官方 Logo）：

```text
[Claude] MyProject · ✅已完成
状态：任务已完成
目标：重构通知引擎并补齐回归测试
完成：19:50｜耗时：3分28秒
后续：核对手表显示效果
```

```text
[AGY] MyProject · 👤需选择
状态：需要你选择
目标：选择主推送通道方案
时间：19:52
操作：返回 Antigravity 回答问题
```

---

## 3 分钟快速开始

### 第 1 步：下载项目并注册全局命令 `watch-notify`

```powershell
git clone https://github.com/Dabuguo9jiaru/ai-watch-notify.git
cd ai-watch-notify
.\scripts\register-shortcut.ps1
. $PROFILE
```

注册完成后，在**任意目录**直接输入 `watch-notify` 即可打开终端控制台。

### 第 2 步：配置推送通道（推荐 iPhone 用 Bark，微信用 PushPlus，安卓用 ntfy）

运行 `watch-notify` → **`2. 推送通道管理`**：
- **Bark（iPhone 推荐，免费无限条数）**：在 iPhone 安装 Bark App，复制首页推送链接（如 `https://api.day.app/22位短Key/...`）粘贴保存；并在 iPhone「设置 → 通知 → Bark」开启**即时通知（Time Sensitive）**，在 Garmin Connect 开启 Bark 智能通知转发。
- **PushPlus（微信接收）**：绑定 PushPlus 微信服务号并填入 Token（实名免费 200 条/天）。
- **ntfy（iOS / 安卓跨平台）**：订阅任意唯一 Topic 名称并填入。

配置完成后，返回主菜单选 **`3 → 2`** 发一条真实测试消息，确认手机与手表震动收到。

### 第 3 步：一键接入你的 AI 智能体

运行 `watch-notify` → **`1. 智能体管理` → `1. 从常见智能体目录一键添加 / 接入`**：

| 接入模式 | 支持的智能体 | 说明 |
| :--- | :--- | :--- |
| **一键自动写配置** | **Claude Code**、**Codex Desktop**、**Antigravity**、**Gemini CLI**、**Cursor**、**Windsurf** | 自动生成 `.bak` 备份并安全合并 Hook（Claude / Codex 托管目录需管理员权限） |
| **纳管 + 专属命令** | **OpenCode**、**Aider**、**Cline / Roo**、**Trae**、**GitHub Copilot**、**Kiro** | 自动纳入统一管理与过滤，并生成专属触发命令 |
| **任意自定义脚本** | 清单底部输入 **`M`** 手动新增 | 支持 Python 训练脚本、构建任务或任何自定义 Agent |

---

## 常用 CLI 命令

```powershell
watch-notify                                # 打开交互式终端控制台
watch-notify status                         # 查看所有智能体与通道健康状态
watch-notify test                           # 运行 29 项语法 + Dry-Run + 沙箱合并回归测试
watch-notify cleanup                        # 清理过期日志（30天）与会话状态（7天）
watch-notify check-update                   # 检查 GitHub 是否有新版本
watch-notify update                         # 一键同步更新（保留本地凭据与配置）
watch-notify install -AgentId antigravity   # 命令行一键接入指定智能体
watch-notify uninstall -AgentId gemini-cli  # 命令行一键卸载指定智能体 Hook
watch-notify send -AgentId train -Status completed -Project "Train" -Goal "模型训练完成"
```

---

## 目录结构

```text
.
├─ watch-notify.ps1                 # 终端控制面板 & CLI 入口
├─ core/
│  ├─ NotifyCore.psm1               # 共享内核（脱敏、短目标、去重、安静时段、自动清理）
│  ├─ Providers.psm1                # 5 大推送通道（Bark / PushPlus / ntfy / Pushover / Webhook）
│  └─ AgentManager.psm1             # 12 智能体目录、健康检查、一键备份合并与卸载
├─ adapters/
│  ├─ claude-code.ps1               # Claude Code 原生适配器
│  ├─ codex-desktop.ps1             # Codex Desktop 原生适配器
│  ├─ antigravity.ps1               # Antigravity 原生适配器（支持多轮精准计时）
│  └─ generic-cli.ps1               # 通用 CLI / 自定义智能体适配器
├─ config/
│  ├─ settings.example.json         # 非敏感策略模板（本地 settings.json 已忽略）
│  └─ secrets.example.json          # 凭据模板（本地 secrets.json 已忽略）
├─ scripts/
│  ├─ register-shortcut.ps1         # 一键注册全局命令 watch-notify
│  └─ test-suite.ps1                # 29 项自动化回归测试（含 GitHub Actions CI）
├─ .github/workflows/ci.yml         # Windows CI：每次 Push / PR 自动运行回归测试
└─ Claude-Code-Pushover-Garmin通知教程.md  # 详细的系统托管配置原理与排障手册
```

---

## 安全与隐私设计

- **凭据隔离**：所有 Key/Token 仅保存在本地 `config/secrets.json`（已列入 `.gitignore`），绝不写入脚本、Hook 配置或日志。
- **自动脱敏**：内置正则自动屏蔽 `api_key`、`token`、`Bearer`、`sk-*`、`ghp_*` 及 Markdown 代码块，避免敏感代码发到手表。
- **永不阻断智能体**：所有适配器均捕获异常并以 `exit 0` 安全退出，推送失败绝不影响 AI 正常工作。

## 常见问题

- **Bark 推送报错 `(400) 错误的请求`**：请确认填写的是 Bark 首页推送链接中的 **22 位短 Key**，而不是设置页里的 64 位 APNs DeviceToken。
- **iPhone 收到有几十秒延迟**：请确认 iPhone「设置 → 通知 → Bark」已开启 **即时通知（Time Sensitive）** 且投递方式为“即时推送”。
- **Claude Code / Codex 一键接入提示权限不足**：因系统托管目录位于 `Program Files` / `ProgramData`，请右键“以管理员身份运行” PowerShell 后再执行 `watch-notify`。

## License

[MIT](LICENSE)
