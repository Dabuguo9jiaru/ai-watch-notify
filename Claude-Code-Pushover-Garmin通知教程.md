# Claude Code 与 Codex Desktop 任务通知到 iPhone 与 Garmin 手表：零基础复刻教程

> 本教程实现的效果：Claude Code 或 Codex Desktop 完成任务、等待输入、请求权限或需要你选择方案时，通过 Pushover 把通知发送到 iPhone，再由 Garmin Connect 转发到 Garmin 手表。Claude Code 还可以通过独立的失败事件发送任务失败提醒。
>
> 本教程默认你已经可以正常使用 Claude Code。你不需要理解 Hook 的底层原理，只需按顺序完成配置、复制提示词并进行测试。

---

## 一、最终效果

配置完成后的通知链路：

```text
Claude Code
    ↓
Claude Code Hook
    ↓
Windows PowerShell 通知脚本
    ↓
Pushover API
    ↓
iPhone 上的 Pushover
    ↓
Garmin Connect 智能通知
    ↓
Garmin 手表震动并显示通知
```

通知只保留关键节点：

| 事件 | 是否通知 |
|---|---:|
| 任务完成 | 是 |
| 任务失败或 API 超时 | 是 |
| Claude 等待你输入 | 是 |
| Claude 请求权限 | 是 |
| Claude 让你选择方案 | 是 |
| 提交任务、开始计时 | 不通知 |
| 读取文件 | 不通知 |
| 修改代码 | 不通知 |
| 搜索内容 | 不通知 |
| 运行普通工具 | 不通知 |
| 后台 Agent 单独完成 | 不通知 |

这样可以避免开发过程中出现大量无效震动。

通知示例：

```text
✅ 佳明配置

状态：任务已完成
目标：优化通知模板；增加完成时间…
完成：22:07｜耗时：3分28秒
后续：核对手表显示效果
```

需要选择时：

```text
👤 佳明配置

状态：需要你选择
目标：优化通知模板；增加选择提醒
时间：22:03
操作：返回 Claude Code 选择
```

---

## 二、准备 Pushover

### 1. 创建 Pushover 账户

打开 Pushover 官网：

<https://pushover.net/>

注册并登录账户。

登录后，页面中可以看到你的 **User Key**。先记住它所在的位置，不要公开发送给其他人。

### 2. 创建 Pushover 应用

在 Pushover 网站中找到创建应用或 API Token 的入口，创建一个新应用。

名称可以填写：

```text
Claude Code Notification
```

创建后会得到 **Application API Token**。

最终你需要准备两项信息：

```text
Application API Token
User Key
```

这两项都属于敏感凭据：

- 不要写进公开教程或截图；
- 不要直接粘贴到与 AI 的对话中；
- 不要写死在 PowerShell 脚本中；
- 不要提交到 Git；
- 后续只填写到本地凭据文件中。

### 3. 安装 iPhone Pushover

在 iPhone 上安装并登录 Pushover。

确认 iPhone 已允许 Pushover：

- 显示通知；
- 在锁定屏幕显示；
- 在通知中心显示；
- 播放声音或震动（根据个人需要设置）。

如果开启了“专注模式”或“定时推送摘要”，测试时建议暂时关闭，避免误判通知链路失败。

---

## 三、开启 Garmin 手表通知

先确认 Garmin Connect 已经和手表正常配对并可以同步。

在 iPhone、Garmin Connect 和手表中检查以下内容：

1. iPhone 允许 Garmin Connect 使用蓝牙并发送通知。
2. Garmin Connect 中已开启“智能通知”或类似选项。
3. Pushover 被允许转发到 Garmin 手表。
4. 手表没有处于会屏蔽通知的模式。
5. iPhone 与手表保持蓝牙连接。

不同版本的 Garmin Connect 菜单名称可能略有区别。如果找不到，可以在 Garmin Connect 的设备设置中搜索“通知”或“智能通知”。

> Pushover 并不是直接向 Garmin 手表发送消息。实际过程是 Pushover 通知先到 iPhone，再由 Garmin Connect 转发给手表。因此必须先确保 iPhone 能收到通知。

---

## 四、把 API 配置与通知 Hooks 分开

### 1. 为什么需要分开

如果你经常使用 API 中转商、代理管理器或模型切换工具，需要特别注意：这类工具通常会整体重写用户级配置文件：

```text
C:\Users\<你的用户名>\.claude\settings.json
```

它们主要维护 API 地址、认证信息、代理和模型路由，不一定保留自己不认识的 `hooks` 节点。如果把通知 Hooks 也放在这个文件中，切换 API 后可能出现以下现象：

- Claude Code 仍能正常调用模型；
- Pushover 脚本本身也没有损坏；
- 但是 `hooks` 已经被配置工具覆盖；
- 完成任务后不再触发通知，而且可能没有明显报错。

本教程改用“配置职责分离”方案：API 工具继续管理用户级设置，通知 Hooks 则固定放在 Windows 官方全局托管配置中。这样切换 API 或中转商时，不会再因为用户级文件被重写而丢失 Hooks。

### 2. 三类配置文件的职责

| 文件 | 保存内容 | 是否允许 API 切换工具重写 |
|---|---|---:|
| `C:\Users\<用户名>\.claude\settings.json` | Claude Code 的 API Endpoint、认证、中转、代理、模型路由和个人偏好 | 是 |
| `C:\Program Files\ClaudeCode\managed-settings.json` | Claude Code 的全局 Hooks，以及机器上已有的其他托管策略 | 否，应由管理员维护 |
| `C:\Users\<用户名>\.codex\config.toml` | Codex Desktop 的 API、账号路由、模型和用户设置 | 是 |
| `C:\ProgramData\OpenAI\Codex\config.toml` | 启用 Codex 系统级 Hooks 功能 | 否，应由管理员维护 |
| `C:\ProgramData\OpenAI\Codex\requirements.toml` | Codex 系统级托管 Hook 条目 | 否，应由管理员维护 |
| `claude-pushover\pushover-config.json` | Pushover Application API Token 和 User Key，可供两套通知脚本只读复用 | 否，只由用户本地维护 |

> 正确的 Windows 全局托管路径是 `C:\Program Files\ClaudeCode\managed-settings.json`。不要使用 `C:\ProgramData\ClaudeCode\managed-settings.json`，Claude Code 不会按本方案从该错误位置加载策略。

全局托管配置只对会读取该文件的本机 Claude Code 运行时生效，包括 Claude Code CLI 及其官方 IDE 集成。它不是 Claude API 账户级设置，因此独立调用 Claude API 的第三方应用不会自动使用这些 Hooks。

### 3. 管理员权限和组织策略

`C:\Program Files\` 是受保护目录，创建或修改 `managed-settings.json` 通常需要管理员权限：

1. 在开始菜单中找到 Windows PowerShell 或 Windows Terminal。
2. 右键选择“以管理员身份运行”。
3. 接受 Windows UAC 提示。
4. 确认目标文件的完整路径正是：

   ```text
   C:\Program Files\ClaudeCode\managed-settings.json
   ```

如果仍然显示 `Access denied` 或“拒绝访问”，设备可能受到组织策略或安全软件管理。不要通过夺取文件所有权、削弱 ACL 或关闭安全软件来绕过策略，应联系设备管理员。

这份文件可能影响同一台 Windows 设备上的其他 Claude Code 用户。修改时只合并本教程需要的 Hooks，并保留已有托管设置。

### 4. 迁移前备份

如果以前已经把 Hooks 写在用户级 `settings.json`，迁移前执行以下准备：

1. 暂时关闭可能正在改写配置的 API 中转或代理管理工具。
2. 为用户级 `settings.json` 创建带时间戳的备份。
3. 如果全局 `managed-settings.json` 已存在，也为它创建带时间戳的备份。
4. 确认原文件和备份都是有效 JSON。
5. 不要把备份内容粘贴到聊天、截图或公开仓库，因为用户级配置可能含有 API Key、认证 Token 或私有中转地址。

迁移时只处理顶层 `hooks` 节点：

- 用户级 API、代理、中转、认证和模型配置全部留在原处；
- 将用户级的 `hooks` 合并到全局托管文件；
- 保留全局托管文件中原有的其他键和其他 Hooks；
- 同一事件和同一命令不要重复添加；
- 先验证全局 Hooks 已生效，再从用户级文件删除重复的 `hooks`；
- 不把 Pushover Token、User Key 或 Anthropic API 凭据写入任何 Claude Code settings 文件。

如果全局文件已经存在，**不能**用一个只包含 `hooks` 的新文件直接覆盖它。应读取现有 JSON，在顶层合并 `hooks`，再写回并验证。

### 5. 全局 Hooks 配置示例

下面示例展示本教程所需的五类 Hook。请把 `E:\\你的目录\\claude-pushover\\pushover-notify.ps1` 替换为通知脚本的真实绝对路径。

> 下面是需要合并到托管配置中的结构示例，不是让你覆盖已有文件的命令。示例不包含任何 Pushover 或 Claude API 凭据。

```json
{
  "hooks": {
    "UserPromptSubmit": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "powershell.exe",
            "args": [
              "-NoLogo",
              "-NoProfile",
              "-NonInteractive",
              "-ExecutionPolicy",
              "Bypass",
              "-File",
              "E:\\你的目录\\claude-pushover\\pushover-notify.ps1"
            ],
            "async": false,
            "timeout": 10
          }
        ]
      }
    ],
    "PreToolUse": [
      {
        "matcher": "AskUserQuestion",
        "hooks": [
          {
            "type": "command",
            "command": "powershell.exe",
            "args": [
              "-NoLogo",
              "-NoProfile",
              "-NonInteractive",
              "-ExecutionPolicy",
              "Bypass",
              "-File",
              "E:\\你的目录\\claude-pushover\\pushover-notify.ps1"
            ],
            "async": true,
            "timeout": 30
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "powershell.exe",
            "args": [
              "-NoLogo",
              "-NoProfile",
              "-NonInteractive",
              "-ExecutionPolicy",
              "Bypass",
              "-File",
              "E:\\你的目录\\claude-pushover\\pushover-notify.ps1"
            ],
            "async": false,
            "timeout": 30
          }
        ]
      }
    ],
    "StopFailure": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "powershell.exe",
            "args": [
              "-NoLogo",
              "-NoProfile",
              "-NonInteractive",
              "-ExecutionPolicy",
              "Bypass",
              "-File",
              "E:\\你的目录\\claude-pushover\\pushover-notify.ps1"
            ],
            "async": true,
            "timeout": 30
          }
        ]
      }
    ],
    "Notification": [
      {
        "matcher": "permission_prompt|agent_needs_input",
        "hooks": [
          {
            "type": "command",
            "command": "powershell.exe",
            "args": [
              "-NoLogo",
              "-NoProfile",
              "-NonInteractive",
              "-ExecutionPolicy",
              "Bypass",
              "-File",
              "E:\\你的目录\\claude-pushover\\pushover-notify.ps1"
            ],
            "async": true,
            "timeout": 30
          }
        ]
      }
    ]
  }
}
```

`Stop` 必须使用 `async=false`。如果使用 `async=true`，Claude Code 主进程结束时，异步 PowerShell 子进程可能来不及完成 Pushover 请求，表现为任务已结束但手机没有收到通知。`timeout=30` 是 Hook 的最大等待时间，而通知脚本内的 Pushover HTTP 超时仍为 15 秒，为日志记录和安全退出留出余量。

### 6. Codex Desktop 的托管 Hooks 配置

Codex Desktop 不能直接复用 Claude Code 的 `managed-settings.json`。两者虽然都能调用 PowerShell 脚本发送 Pushover，但 Hook 配置格式和系统级存放位置不同。

推荐把 Codex 的文件分为三层：

```text
C:\Users\<用户名>\.codex\config.toml
└─ API、账号路由、模型和用户设置，由 API 切换工具维护

C:\ProgramData\OpenAI\Codex\config.toml
└─ 启用 Codex Hooks 功能

C:\ProgramData\OpenAI\Codex\requirements.toml
└─ 保存 Codex 系统级托管 Hook 条目

当前工作目录\codex-pushover\
├─ codex-pushover-notify.ps1
├─ logs\
└─ state\
```

这样即使 API 切换工具重写整个用户级 `.codex` 配置，位于 `C:\ProgramData\OpenAI\Codex` 的托管 Hooks 和独立通知脚本也不会被删除。

首先在下面文件中启用 Hooks：

```text
C:\ProgramData\OpenAI\Codex\config.toml
```

内容为：

```toml
[features]
hooks = true
```

然后把托管 Hook 条目直接写入：

```text
C:\ProgramData\OpenAI\Codex\requirements.toml
```

下面是简化后的配置结构。请把通知脚本路径替换为自己的真实绝对路径：

```toml
[hooks]
windows_managed_dir = 'C:\ProgramData\OpenAI\Codex\managed-hooks'

[[hooks.UserPromptSubmit]]

[[hooks.UserPromptSubmit.hooks]]
type = "command"
command = 'powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "D:\你的目录\codex-pushover\codex-pushover-notify.ps1"'
timeout = 10

[[hooks.PreToolUse]]
matcher = "^request_user_input$"

[[hooks.PreToolUse.hooks]]
type = "command"
command = 'powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "D:\你的目录\codex-pushover\codex-pushover-notify.ps1"'
timeout = 30

[[hooks.PermissionRequest]]

[[hooks.PermissionRequest.hooks]]
type = "command"
command = 'powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "D:\你的目录\codex-pushover\codex-pushover-notify.ps1"'
timeout = 30

[[hooks.Stop]]

[[hooks.Stop.hooks]]
type = "command"
command = 'powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "D:\你的目录\codex-pushover\codex-pushover-notify.ps1"'
timeout = 30
```

各事件的用途：

| Codex 事件 | 用途 |
|---|---|
| `UserPromptSubmit` | 只记录开始时间和脱敏后的任务短目标，不发送通知 |
| `PreToolUse` + `request_user_input` | Codex 请求选择或输入时发送通知 |
| `PermissionRequest` | Codex 请求授权时发送通知 |
| `Stop` | Codex 一轮正常结束时发送通知 |

需要注意：

- `windows_managed_dir` 是托管 Hook 的来源标识和基准路径，不表示 Codex 会自动加载该目录里的 `hooks.json`；本方案的托管 Hook 条目必须直接写在 `requirements.toml` 的 `[hooks]` 下。
- 不要设置 `allow_managed_hooks_only = true`，否则可能禁用已有的用户、项目或插件 Hooks。
- Codex 没有 Claude Code 的 `StopFailure` 等价事件，因此不要照搬 Claude Code 的五类事件配置。
- `codex-pushover-notify.ps1` 可以只读复用现有 `claude-pushover\pushover-config.json`，不需要复制 Token 和 User Key；两套脚本应使用各自独立的日志和状态目录。
- `C:\ProgramData\` 通常需要管理员权限。写入前应读取并备份已有 `config.toml` 和 `requirements.toml`，然后合并配置，不能覆盖无关策略。
- 配置完成后完全退出并重启 Codex Desktop，再在“设置 → 钩子”中刷新。正常情况下应看到 `UserPromptSubmit`、`PreToolUse`、`PermissionRequest` 和 `Stop` 四类系统托管 Hook。

### 7. 迁移后的验证和回滚

迁移完成后，应启动一个**新的 Claude Code 会话**，让新进程重新加载托管配置。先使用 dry-run 验证五类事件，再执行一次真实 `Stop` 测试。

如果 Claude Code 或通知出现异常：

1. 关闭当前测试会话。
2. 以管理员权限恢复迁移前的 `managed-settings.json` 备份，或删除本次新增的 Hooks。
3. 恢复迁移前的用户级 `settings.json` 备份。
4. 重新打开 API 中转工具，确认它仍能读取原有 API 配置。
5. 启动新的 Claude Code 会话进行检查。

回滚配置迁移不等于删除 `pushover-config.json`。除非你要彻底撤销通知系统，否则不需要删除或公开 Pushover 凭据文件。

---

## 五、让 Claude Code 自动创建通知系统

不建议零基础用户手工编写 PowerShell Hook。最简单的方法是：在你准备存放通知文件的目录中打开 Claude Code，把下面的完整提示词发送给它，让 Claude Code 自动检查、创建和配置。

### 推荐目录

可以先在你容易管理的位置创建一个工作目录，例如：

```text
D:\Claude通知
```

然后用 Claude Code 打开该目录。

Claude Code 最终会创建类似结构：

```text
当前工作目录
└─ claude-pushover
   ├─ pushover-config.json
   ├─ pushover-notify.ps1
   ├─ .gitignore
   ├─ logs
   │  └─ pushover-notify.log
   └─ state
      └─ 会话状态文件.json
```

其中：

- `pushover-config.json`：只保存 Pushover 凭据；
- `pushover-notify.ps1`：接收 Claude Code 事件并发送通知；
- `logs`：保存脱敏后的运行结果；
- `state`：保存任务开始时间和本轮任务目标；
- `.gitignore`：避免凭据、日志和状态文件被提交到 Git。

---

## 六、首次部署使用的优化提示词

将下面整段提示词复制给 Claude Code。

> 注意：提示词中不要填入真实 Token 或 User Key。让 Claude Code 先创建占位配置文件，文件创建完成后再由你手动填写。

```text
你现在是我的 Claude Code 通知系统配置助手。请直接在当前 Windows 工作目录中创建一套 Claude Code → Pushover → iPhone → Garmin 手表的任务通知系统。

目标：
当 Claude Code 出现关键节点时，通过 Pushover 通知 iPhone，并由 Garmin Connect 转发到手表。只通知关键节点，避免普通工具调用造成通知疲劳。

请实际检查、创建文件、合并配置并验证，不要只给我示例。

一、安全要求
1. 不允许在 PowerShell 脚本、settings.json、日志或输出中写死或显示真实 Pushover Application API Token 和 User Key。
2. Token 和 User Key 必须从独立的 pushover-config.json 读取。
3. 配置文件先写占位符，创建后提示我手动填写；不要向我索要真实凭据。
4. pushover-config.json、state/、logs/ 必须加入 .gitignore。
5. 对 pushover-config.json 设置 Windows ACL：保留当前用户需要的读写权限和 SYSTEM 必要权限，移除不必要继承；操作前先查看现有 ACL。
6. 所有日志和通知内容必须脱敏常见 Token、API Key、密码、Bearer Token 和 User Key。
7. 通知脚本失败不能阻断 Claude Code，脚本最终安全退出。
8. 修改任何 Claude Code 配置前必须读取并创建时间戳备份；用户级 `C:\Users\<用户名>\.claude\settings.json` 和全局 `C:\Program Files\ClaudeCode\managed-settings.json` 都要分别备份。
9. API、中转、代理、认证、模型路由和个人偏好保留在用户级 settings.json；通知 Hooks 必须合并到 `C:\Program Files\ClaudeCode\managed-settings.json`，不得继续写入用户级 settings.json。
10. 如果 managed-settings.json 已存在，必须保留其中全部已有策略并做 JSON 合并，不能用只含 Hooks 的文件覆盖。
11. 修改 `C:\Program Files\` 下的托管配置需要管理员权限。无管理员权限或遇到组织策略拒绝时，应停止并报告，不得退回把 Hooks 写入用户级 settings.json，也不得绕过系统策略。

二、文件位置
在当前工作目录创建：
claude-pushover\pushover-config.json
claude-pushover\pushover-notify.ps1
claude-pushover\.gitignore
claude-pushover\logs\pushover-notify.log
运行时允许创建 claude-pushover\state\

pushover-config.json 使用下面结构，但只能写占位符：
{
  "enabled": true,
  "token": "PUSHOVER_APPLICATION_TOKEN",
  "user": "PUSHOVER_USER_KEY"
}

三、只保留以下关键节点
1. UserPromptSubmit：只在本地记录本轮开始时间和任务目标，不发送 Pushover。
2. PreToolUse，matcher 为 AskUserQuestion：发送“需要你做出选择”。
3. Stop：发送“任务已完成”。
4. StopFailure：发送“任务执行失败”；识别 API 超时、网络连接失败和其他错误。
5. Notification：只匹配 permission_prompt 和 agent_needs_input，分别发送“需要授权”和“需要你输入”。

不要为 Read、Write、Edit、Glob、Grep、Bash 或其他普通工具配置通知。
不要发送 agent_completed 通知，避免和 Stop 重复。
不要发送任务开始通知。

四、Pushover 等级
不设置 priority 参数，所有消息使用 Pushover 默认等级。

五、通知模板
Pushover 标题使用：事件图标 + 当前项目文件夹名称。
例如：
✅ 佳明配置
👤 佳明配置
🔐 佳明配置
❌ 佳明配置
⏱ 佳明配置
📡 佳明配置

任务完成正文（按手表阅读顺序，状态必须在第一行）：
状态：任务已完成
目标：<本轮任务目标的手表短版，最多约 40 个字符>
完成：<本地 HH:mm>｜耗时：<本轮用户提交到完成的时长>
后续：<只有确实需要用户操作时才显示，尽量简短>

需要选择正文：
状态：需要你选择
目标：<本轮任务目标的手表短版，最多约 40 个字符>
时间：<本地 HH:mm>
操作：返回 Claude Code 选择

需要授权或输入时采用相同的简短结构。
失败时增加脱敏并截断的原因，以及一条后续处理建议。

六、任务目标提取
不得额外调用任何模型，不增加 API Token 消耗。
在 UserPromptSubmit Hook 中，使用本地 PowerShell 字符串和正则规则，从本轮原始用户输入提取任务目标：
1. 保留多段有效要求，不只截取开头第一句。
2. 多段内容使用中文分号压缩。
3. “保留：”和“忽略：”下面的列表分别压缩为“保留：A、B”和“忽略：A、B”。
4. 忽略只用于排版的单独引导行，例如“例如：”“建议设计：”“优化：”。
5. 本地状态文件可以保存最长约 260 个字符的较完整任务目标，用于后续处理。
6. 发送到 Pushover 和手表时，另行生成最多约 40 个字符的“手表短目标”：优先保留前面的完整任务片段，超长时添加省略号。
7. 通知正文最长约 260 个字符，状态必须放在目标之前，时间和耗时合并为一行，确保小屏首先显示关键状态。
8. 状态文件只保存开始时间和经过脱敏、截断的较完整任务目标，不保存完整对话。
9. 兼容旧状态文件缺少新字段的情况。

七、PowerShell 要求
1. 兼容 Windows PowerShell 5.1。
2. 脚本使用 UTF-8，处理 stdin JSON 的 UTF-8 编码。
3. 使用 Invoke-RestMethod 向 https://api.pushover.net/1/messages.json 发送 token、user、title、message。
4. API 超时设置为 15 秒。
5. 任何异常只写脱敏日志，不输出凭据。
6. 增加仅由环境变量 CLAUDE_PUSHOVER_DRY_RUN=1 启用的离线测试模式；该模式只写最终标题和正文到脱敏日志，不访问 Pushover。

八、Claude Code 全局托管 Hooks
不要把 Hooks 写入用户级 settings.json。用户级文件继续由 API 中转或代理工具管理，只保留 API、认证、代理、模型路由和其他个人设置。

将 Hooks 合并到 Windows 官方全局托管配置：
C:\Program Files\ClaudeCode\managed-settings.json

不要使用 C:\ProgramData\ClaudeCode\managed-settings.json。

写入前必须：
1. 读取并备份用户级 settings.json。
2. 读取并备份已存在的 managed-settings.json。
3. 保留两份文件中所有不属于本教程 Hooks 的已有配置。
4. 只迁移或合并顶层 hooks 节点，不迁移 API Key、Endpoint、代理、中转或模型配置。
5. 使用管理员权限修改 Program Files 下的文件；如果无法获得管理员权限，停止并报告，不得改回用户级 Hooks。
6. 全局文件已存在时采用对象合并，不能整体覆盖。

Hook 命令使用 Windows exec 形式：
command = powershell.exe
args 包含 -NoLogo、-NoProfile、-NonInteractive、-ExecutionPolicy、Bypass、-File 和脚本绝对路径。

UserPromptSubmit 必须设置 async=false、timeout=10，以便先完成本轮状态记录。
Stop 必须设置 async=false、timeout=30，确保 Claude Code 结束前等待 Pushover 请求完成或受控超时。
PreToolUse / AskUserQuestion、StopFailure 和 Notification 使用 async=true、timeout=30。
PowerShell 脚本内的 Pushover HTTP 超时保持 15 秒，并在任何异常后写脱敏日志、安全退出，不能无限等待或泄露凭据。

九、验证要求
1. 检查用户级 settings.json 和全局 managed-settings.json 都是有效 JSON。
2. 确认用户级 settings.json 中的 API、中转、代理、认证和个人设置未丢失，并且本教程的 Hooks 已迁移到 managed-settings.json。
3. 确认 managed-settings.json 含 UserPromptSubmit、PreToolUse / AskUserQuestion、Stop、StopFailure 和 Notification 五类 Hook，且没有重复命令。
4. 确认 UserPromptSubmit 为 async=false、timeout=10；Stop 为 async=false、timeout=30；其余通知 Hook 为 async=true、timeout=30。
5. 使用 PowerShell Parser 检查脚本语法错误为 0。
6. 使用 dry-run 模拟 UserPromptSubmit、AskUserQuestion、Stop、StopFailure、permission_prompt 和 agent_needs_input。
7. 验证普通工具没有通知 Hook，也不发送 agent_completed 通知。
8. 验证 Pushover 请求体不包含 priority。
9. 验证日志和输出不包含真实凭据，dry-run 不访问 Pushover API。
10. 清理模拟产生的测试状态文件，但不得删除真实凭据、已有日志或其他项目文件。
11. 离线验证通过后，在 `CLAUDE_PUSHOVER_DRY_RUN=1` 环境下启动一个新的 Claude Code 会话或子进程，确认它重新加载全局托管配置；执行一个不修改文件的极简任务触发 Stop。填写凭据并获得用户明确确认前，不得在此步骤发起真实 Pushover 请求。
12. 检查脱敏日志中出现 UserPromptSubmit 和 Stop；Stop 必须在 30 秒内同步结束，并记录 success、受控失败或超时之一。
13. 在最终报告中说明两份配置的备份位置、合并结果和回滚方法。

完成文件创建和离线验证后暂停，告诉我 pushover-config.json 的位置，让我手动填写 Application API Token 和 User Key。此时不要执行真实发送测试。等我明确回复“凭据已填写，可以测试”后，再继续真实测试。

最后用简体中文报告：
- 创建或修改了哪些文件；
- 用户级 settings.json 和全局 managed-settings.json 的备份位置；
- Hooks 合并到全局托管配置的结果；
- 配置文件填写位置；
- 离线验证和新 Claude Code 进程验证结果；
- 如果需要回滚，应恢复哪个备份；
- 下一步我需要做什么。
```

---

## 七、手动填写 Pushover 凭据

Claude Code 创建文件后，会告诉你 `pushover-config.json` 的位置。

打开该文件：

```json
{
  "enabled": true,
  "token": "PUSHOVER_APPLICATION_TOKEN",
  "user": "PUSHOVER_USER_KEY"
}
```

把占位符替换为自己在 Pushover 网站获得的内容：

```json
{
  "enabled": true,
  "token": "在这里填写 Application API Token",
  "user": "在这里填写 User Key"
}
```

保存文件。

不要把填写后的文件内容复制回聊天，也不要截图公开。

---

## 八、先在终端测试 Pushover 到手机和手表

这一步只测试：

```text
电脑 → Pushover → iPhone → Garmin 手表
```

打开 Windows PowerShell，先把下面第一行路径改为自己的配置文件路径，再执行：

```powershell
$configPath = "D:\Claude通知\claude-pushover\pushover-config.json"
$config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json

$body = @{
    token   = $config.token
    user    = $config.user
    title   = "Claude Code 通道测试"
    message = "如果手机和手表都收到这条消息，说明 Pushover 通道已经打通。"
}

$response = Invoke-RestMethod `
    -Uri "https://api.pushover.net/1/messages.json" `
    -Method Post `
    -Body $body `
    -TimeoutSec 15

if ($response.status -eq 1) {
    "Pushover 发送成功，请检查 iPhone 和 Garmin 手表。"
} else {
    "Pushover 没有返回成功状态。"
}
```

这段命令只在内存中读取凭据，不会主动打印 Token 或 User Key。

### 预期结果

1. PowerShell 显示发送成功。
2. iPhone 收到“Claude Code 通道测试”。
3. Garmin 手表收到同一条通知并震动。

### 如果手机没有收到

优先检查：

- Pushover 的 Token 或 User Key 是否填错；
- iPhone 是否登录了同一个 Pushover 账户；
- iPhone 是否允许 Pushover 通知；
- 专注模式或通知摘要是否拦截了通知；
- 电脑网络是否可以访问 Pushover。

### 如果手机收到、手表没有收到

说明 Claude Code 和 Pushover 不是问题，应该检查：

- Garmin Connect 与手表是否保持连接；
- Garmin Connect 的智能通知是否开启；
- Pushover 是否允许转发到手表；
- iPhone 蓝牙和 Garmin Connect 后台权限；
- 手表当前模式是否屏蔽通知。

---

## 九、通知通道成功后的真实 Hook 测试

当上一节测试成功，并且你已经填写好凭据后，在 Claude Code 中发送：

```text
Pushover 凭据已经手动填写完成，电脑到 iPhone 和 Garmin 手表的测试通知也已收到。

请继续完成真实 Hook 验证：
1. 不允许读取或输出 Token、User Key、Anthropic API 凭据或中转认证信息的真实值。
2. 确认用户级 C:\Users\<用户名>\.claude\settings.json 和全局 C:\Program Files\ClaudeCode\managed-settings.json 都是有效 JSON。
3. 确认用户级文件仍保留 API、中转、代理和个人设置；本教程的五类 Hooks 位于 managed-settings.json，并且没有重复定义。
4. 确认 Stop Hook 是 async=false、timeout=30；不要把它改为异步。
5. 启动一个新的 Claude Code 会话或子进程，让它重新加载全局托管配置，再真实测试一次 Stop 完成通知。
6. 使用 AskUserQuestion 给我一个“已收到 / 未收到”的选择，以真实测试 PreToolUse / AskUserQuestion 通知。
7. 检查脱敏日志是否记录 UserPromptSubmit 和 Stop，并确认 Stop 在 30 秒内结束且记录 success。
8. 不测试普通文件读取、写入和搜索通知，因为这些事件本来就不应发送。
9. 测试完成后报告两份配置、Hook 子进程、Pushover、iPhone 和 Garmin 手表每一层是否通过，不要输出任何凭据。
```

### 完成通知测试

也可以直接给 Claude Code 一个很简单的任务：

```text
请回复“任务完成通知测试已结束”，不要修改任何文件。
```

Claude 停止后，应该收到类似通知：

```text
✅ 当前项目文件夹名

状态：任务已完成
目标：回复任务完成通知测试已结束
完成：22:20｜耗时：数秒
```

### 选择通知测试

让 Claude 使用选择框询问你：

```text
请使用 AskUserQuestion 让我选择“已收到通知”或“未收到通知”，用于测试需要选择时的 Pushover 提醒。
```

选择框显示前，手机和手表应该收到：

```text
👤 当前项目文件夹名

状态：需要你选择
目标：测试选择时的 Pushover 提醒
时间：22:21
操作：返回 Claude Code 选择
```

### 切换 API 后的快速回归测试

首次验证通过后，建议在下一次正常切换 API、中转商或代理配置时执行一次快速回归：

1. 让 API 管理工具完成对用户级 `settings.json` 的更新。
2. 不要手工把 Hooks 复制回用户级文件。
3. 确认 `C:\Program Files\ClaudeCode\managed-settings.json` 仍存在且 JSON 有效。
4. 完全关闭旧 Claude Code 会话，再启动一个新会话。
5. 发送：

   ```text
   完成通知回归测试，请只回复“测试完成”。
   ```

6. 检查日志是否依次出现新的 `UserPromptSubmit` 和 `Stop`，并确认 `Stop` 为 `status=success`。
7. 确认 iPhone 和 Garmin 手表都收到完成通知。

如果这次测试通过，就证明 API 连接配置与通知 Hooks 已经成功分离。以后切换 API 一般不需要重新部署通知脚本或恢复 Hooks。

---

## 十、如何判断配置成功

满足下面条件即可认为完整通道已经打通：

- [ ] PowerShell 直接测试返回成功；
- [ ] iPhone 收到测试通知；
- [ ] Garmin 手表收到并震动；
- [ ] 用户级 settings.json 中的 API、中转、代理和个人设置未丢失；
- [ ] 本教程的 Hooks 不再依赖用户级 settings.json，而是保存在 `C:\Program Files\ClaudeCode\managed-settings.json`；
- [ ] managed-settings.json 中存在五类关键 Hook，并且没有重复命令；
- [ ] UserPromptSubmit 为 `async=false`、`timeout=10`；Stop 为 `async=false`、`timeout=30`；
- [ ] 新 Claude Code 会话能够加载全局托管策略；
- [ ] Claude 完成任务后收到完成通知；
- [ ] Claude 提供选择框前收到“需要你做出选择”；
- [ ] Claude 等待权限或输入时能收到相应提醒；
- [ ] 读取文件、修改代码和搜索时没有产生通知；
- [ ] 通知中没有 Token、密码或大段代码；
- [ ] 日志中只有脱敏后的成功或错误信息；
- [ ] 两份配置的迁移前备份都可以用于回滚；
- [ ] API 中转工具再次切换 API 或重写用户级 settings.json 后，新的 Stop 测试仍能收到通知。

---

## 十一、常见问题

### 1. `/hooks` 菜单没有完整显示配置，但通知可以收到

全局托管策略不一定以与用户级配置完全相同的方式显示在 `/hooks` 界面中，因此不能只靠菜单判断是否成功。

应同时检查：

- `C:\Program Files\ClaudeCode\managed-settings.json` 是否为有效 JSON；
- 通知脚本绝对路径是否存在；
- 新 Claude Code 会话是否触发对应事件；
- 脱敏日志是否出现 `UserPromptSubmit`、`Stop` 和 `status=success`；
- iPhone 与 Garmin 手表是否实际收到通知。

如果未触发，优先检查管理员权限、托管文件路径、JSON 合并结果，并完全关闭旧会话后启动一个新会话。机器受组织管理时，还要确认是否存在更高优先级的组织策略。

### 2. 切换 API 或中转商后，通知又失效了

先判断 Hooks 是否仍被错误地放在用户级文件中：

1. 检查 API 工具是否刚刚重写了 `C:\Users\<用户名>\.claude\settings.json`。
2. 确认通知 Hooks 位于 `C:\Program Files\ClaudeCode\managed-settings.json`，而不是只存在于用户级文件或其备份中。
3. 确认全局文件路径没有误写成 `C:\ProgramData\ClaudeCode\managed-settings.json`。
4. 启动新的 Claude Code 会话，再执行一个极简 Stop 测试。
5. 查看脱敏日志：
   - 没有 `UserPromptSubmit` 或 `Stop`：优先排查 Hook 加载和配置路径；
   - 有 `Stop` 但不是 `success`：排查 PowerShell、网络或 Pushover；
   - 日志为 `success` 但手机未收到：排查 Pushover App、iPhone 通知和网络；
   - 手机收到但手表未收到：排查 Garmin Connect、蓝牙和智能通知。

切换 API 后通常不需要重新安装 Hooks。只要全局托管配置仍在，并且新 Claude Code 进程能够加载它，用户级 API 文件被重写不会删除全局 Hooks。

### 3. 无法保存 managed-settings.json

`C:\Program Files\` 默认需要管理员权限。请从开始菜单以管理员身份运行 PowerShell、Windows Terminal 或编辑器，然后再修改。

如果管理员进程仍被拒绝：

- 检查目标路径是否正确；
- 检查设备是否由公司或学校管理；
- 检查安全软件是否阻止修改托管策略；
- 不要通过夺取所有权、关闭安全软件或修改系统 ACL 来强行绕过；
- 必要时联系设备管理员。

不要因为写入失败就退回把 Hooks 放进用户级 settings.json，否则下次切换 API 时仍可能被覆盖。

### 4. 收到大量重复提醒

让 Claude Code 检查：

- 是否为 `Read`、`Write`、`Edit`、`Bash` 等普通工具配置了通知；
- 是否仍在通知 `agent_completed`；
- 是否同时用多个事件发送同一种完成通知。

推荐只保留本教程列出的关键节点。

### 5. 手表上只显示任务目标，看不到完成或失败状态

这是因为任务目标太长，而且目标排在正文前面。让 Claude Code 按本教程提示词更新脚本：

- 本地状态仍保留较完整任务目标，最长约 260 个字符；
- 通知中另行生成最多约 40 个字符的手表短目标；
- 将“状态”放在通知正文第一行；
- 时间和耗时合并为一行；
- 完整通知控制在约 260 个字符内；
- 不额外调用模型。

这样手表首先显示“任务已完成、需要选择、需要授权或失败”，不会再被长目标占满。

### 6. 中文显示乱码或 JSON 无效

要求 Claude Code：

- 脚本保存为 Windows PowerShell 5.1 能正确读取的 UTF-8；
- 设置标准输入和输出为 UTF-8；
- 测试时使用 UTF-8 字节流传入 JSON；
- 不使用仅 PowerShell 7 支持的语法。

### 7. Telegram 是否也可以使用

Telegram Bot API 本身可以发送消息，但在本次实际环境中，iPhone 只有打开 Telegram 后才同步消息，无法稳定完成“后台推送到手机，再转发到 Garmin”的目标。因此本方案不适合继续使用 Telegram，最终选择了 Pushover。

这不代表所有人的 Telegram 都一定有同样问题；本教程只推荐已经实际打通的 Pushover 方案。

---

## 十二、后续可以继续增加的功能

基础通道稳定后，可以从下面方向继续优化。每次只增加一项，并重新测试手机和手表，避免一次修改过多导致无法定位问题。

### 方向 1：安静时段

例如晚上只通知失败、权限和需要输入，不通知普通完成。

可以对 Claude 说：

```text
请在不改变现有关键 Hook 的前提下，为 Pushover 脚本增加本地安静时段。
安静时段内跳过普通 Stop 完成通知，但仍保留失败、权限请求、等待输入和 AskUserQuestion 选择提醒。
时段写入独立非敏感配置，不写死在脚本中；修改前备份并使用 dry-run 验证。
```

### 方向 2：短时间任务不通知

例如任务少于 30 秒就不发送完成通知，减少频繁震动。

```text
请为现有通知脚本增加“最短完成通知时长”配置。
如果任务耗时少于 30 秒，Stop 只写日志、不发送 Pushover；失败、权限、输入和选择提醒不受影响。
配置值放在独立非敏感设置中，并进行 dry-run 验证。
```

### 方向 3：重复通知去重

```text
请为现有 Pushover Hook 增加会话内去重：同一会话、同一事件和相同正文在短时间内只通知一次。
不得影响失败、权限请求和需要选择的首次通知；状态文件不得保存完整对话或凭据。
```

### 方向 4：日志自动清理

```text
请为 Pushover Hook 增加日志保留策略，只保留最近 30 天日志。
清理失败不能影响 Claude Code，也不能删除脚本、配置、凭据或状态目录以外的文件。
```

### 方向 5：自定义通知模板

```text
请把通知模板、完整任务目标最大长度、手表短目标最大长度和完成通知开关迁移到独立的非敏感配置文件。
默认完整任务目标约 260 个字符，手表短目标约 40 个字符，通知正文约 260 个字符；始终把状态放在目标之前。
保持凭据文件独立，不在模板配置中保存 Token 或 User Key。
修改前备份，兼容现有配置，并用 dry-run 展示每种事件的最终通知内容。
```

### 方向 6：多项目显示别名

```text
请为现有通知脚本增加项目别名映射。
默认标题仍使用工作目录名称；如果非敏感配置中存在该目录对应的别名，则显示别名。
不要在配置中保存完整对话或凭据。
```

---

## 十三、安全检查

完成配置后，请始终遵守：

1. 不在聊天中粘贴真实 Token 或 User Key。
2. 不公开 `pushover-config.json`。
3. 不把凭据、日志和状态文件提交到 Git。
4. 不让通知正文包含完整代码、密码、API Key 或业务机密。
5. 如果凭据曾出现在公开聊天、截图或 Git 中，立即在 Pushover 后台轮换凭据。
6. 修改用户级 settings.json 或全局 managed-settings.json 前分别创建时间戳备份；所有修改必须做 JSON 合并，不能覆盖已有的无关配置。
7. API、中转、代理、认证和模型设置留在用户级 settings.json；通知 Hooks 放在 `C:\Program Files\ClaudeCode\managed-settings.json`，不要混放。
8. 不要把 Anthropic API Key、中转认证 Token、Pushover Token 或 User Key 写入 managed-settings.json。
9. 修改 Program Files 下的全局托管配置时使用管理员权限；遇到组织策略拒绝时停止，不绕过安全策略。
10. 新功能先 dry-run，再进行真实 Pushover 测试。
11. 每次 API 管理工具升级、切换中转商或大幅修改用户级配置后，启动新 Claude Code 会话做一次极简 Stop 回归测试。

---

## 十四、最简复刻流程回顾

如果只看最重要的步骤，就是：

```text
1. 注册 Pushover
2. 获取 Application API Token 和 User Key
3. iPhone 安装 Pushover，并开启通知
4. Garmin Connect 开启智能通知
5. 备份用户级 settings.json 和已有的全局 managed-settings.json
6. 以管理员权限把通知 Hooks 合并到 C:\Program Files\ClaudeCode\managed-settings.json
7. API、中转和代理配置继续留在用户级 settings.json
8. 在 Claude Code 中发送本教程的“首次部署优化提示词”
9. 手动填写 pushover-config.json
10. 用 PowerShell 直连测试 Pushover
11. 确认 iPhone 和手表都收到
12. 启动新的 Claude Code 会话，验证 Stop、失败、权限、输入和选择提醒
13. 切换一次 API 或中转配置后，再启动新会话做极简 Stop 回归测试
```

完成以上步骤后，即可实现 Claude Code 关键任务状态通过 Pushover 通知到 iPhone，并转发到 Garmin 手表。若还要让 Codex Desktop 使用同一通知通道，只需额外在 `C:\ProgramData\OpenAI\Codex\config.toml` 启用 Hooks，并把四类 Codex 托管 Hook 直接配置到 `C:\ProgramData\OpenAI\Codex\requirements.toml`；不要把它们放入容易被 API 切换工具重写的用户级 `.codex` 目录。
