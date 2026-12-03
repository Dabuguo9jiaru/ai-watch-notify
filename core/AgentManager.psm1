# AI Watch Notify - 智能体纳管、Hook 健康检查与一键自动接入模块
Set-StrictMode -Version Latest

function Test-IsAdministrator {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    catch {
        return $false
    }
}

function Backup-ConfigFile {
    param([string]$FilePath)

    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        return $null
    }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backupPath = "$FilePath.before-watch-notify-$stamp.bak"
    Copy-Item -LiteralPath $FilePath -Destination $backupPath -Force
    return $backupPath
}

function Write-Utf8NoBomFile {
    param([string]$FilePath, [string]$Content)

    $dir = Split-Path -Parent $FilePath
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($FilePath, $Content, $utf8NoBom)
}

function Get-AgentTodayStats {
    param([string]$LogPath)

    $stats = [ordered]@{ TodaySent = 0; LastEvent = '无记录' }
    if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) { return $stats }

    $todayPrefix = Get-Date -Format 'yyyy-MM-dd'
    try {
        $lines = Get-Content -LiteralPath $LogPath -Tail 200 -Encoding UTF8 -ErrorAction SilentlyContinue
        foreach ($line in $lines) {
            if ($line.StartsWith($todayPrefix) -and $line -match 'status=success') {
                $stats.TodaySent++
            }
            if ($line -match '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\s*\|\s*event=([^|]+)\|\s*status=([^|]+)') {
                $stats.LastEvent = ('{0} ({1}:{2})' -f $Matches[1].Substring(5, 11), $Matches[2].Trim(), $Matches[3].Trim())
            }
        }
    }
    catch {}
    return $stats
}

function Get-AgentCatalog {
    return @(
        [ordered]@{ Id = 'claude-code';    Name = 'Claude Code';    InstallMode = 'auto'; Description = 'Anthropic CLI/IDE（系统托管 Hook，需管理员）' },
        [ordered]@{ Id = 'codex-desktop';  Name = 'Codex Desktop';  InstallMode = 'auto'; Description = 'OpenAI Codex（系统托管 Hook，需管理员）' },
        [ordered]@{ Id = 'antigravity';    Name = 'Antigravity';    InstallMode = 'auto'; Description = 'Google Antigravity（全局 hooks.json）' },
        [ordered]@{ Id = 'gemini-cli';     Name = 'Gemini CLI';     InstallMode = 'auto'; Description = 'Google Gemini CLI（用户级 settings.json）' },
        [ordered]@{ Id = 'cursor';         Name = 'Cursor';         InstallMode = 'auto'; Description = 'Cursor IDE（用户级 ~/.cursor/hooks.json）' },
        [ordered]@{ Id = 'windsurf';       Name = 'Windsurf';       InstallMode = 'auto'; Description = 'Windsurf IDE（用户级 windsurf/hooks.json）' },
        [ordered]@{ Id = 'opencode';       Name = 'OpenCode';       InstallMode = 'cli';  Description = 'OpenCode 终端智能体（纳管 + 命令/插件接入）' },
        [ordered]@{ Id = 'aider';          Name = 'Aider';          InstallMode = 'cli';  Description = 'Aider CLI（生成 --notifications-command）' },
        [ordered]@{ Id = 'cline';          Name = 'Cline / Roo';    InstallMode = 'cli';  Description = 'VS Code Cline / Roo Code（Rules 触发）' },
        [ordered]@{ Id = 'trae';           Name = 'Trae';           InstallMode = 'cli';  Description = 'Trae IDE（全局 Rules 触发）' },
        [ordered]@{ Id = 'github-copilot'; Name = 'GitHub Copilot'; InstallMode = 'cli';  Description = 'Copilot Agent（指令触发）' },
        [ordered]@{ Id = 'kiro';           Name = 'Kiro';           InstallMode = 'cli';  Description = 'AWS Kiro（Agent Hook 触发）' }
    )
}

function Test-AgentHookHealth {
    param(
        [string]$AgentId,
        [System.Collections.IDictionary]$Settings
    )

    switch ($AgentId) {
        'claude-code' {
            $managedPath = 'C:\Program Files\ClaudeCode\managed-settings.json'
            if (-not (Test-Path -LiteralPath $managedPath -PathType Leaf)) {
                return [ordered]@{ Installed = $false; Mode = '系统托管'; StatusText = '未安装托管配置' }
            }
            try {
                $raw = Get-Content -LiteralPath $managedPath -Raw -Encoding UTF8
                $null = $raw | ConvertFrom-Json
                if ($raw -match 'pushover-notify\.ps1|claude-code\.ps1') {
                    return [ordered]@{ Installed = $true; Mode = '系统托管'; StatusText = '正常 (Program Files)' }
                }
                return [ordered]@{ Installed = $false; Mode = '系统托管'; StatusText = '托管文件存在但未包含本脚本' }
            }
            catch {
                return [ordered]@{ Installed = $false; Mode = '系统托管'; StatusText = '托管 JSON 格式异常' }
            }
        }
        'codex-desktop' {
            $reqPath = 'C:\ProgramData\OpenAI\Codex\requirements.toml'
            if (-not (Test-Path -LiteralPath $reqPath -PathType Leaf)) {
                return [ordered]@{ Installed = $false; Mode = '系统托管'; StatusText = '未安装托管配置' }
            }
            $raw = Get-Content -LiteralPath $reqPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            if ($raw -match 'codex-pushover-notify\.ps1|codex-desktop\.ps1') {
                return [ordered]@{ Installed = $true; Mode = '系统托管'; StatusText = '正常 (ProgramData)' }
            }
            return [ordered]@{ Installed = $false; Mode = '系统托管'; StatusText = '托管文件存在但未包含本脚本' }
        }
        'antigravity' {
            $agyHooks = Join-Path $env:USERPROFILE '.gemini\config\hooks.json'
            if (-not (Test-Path -LiteralPath $agyHooks -PathType Leaf)) {
                return [ordered]@{ Installed = $false; Mode = '全局 Hook'; StatusText = '未安装 hooks.json' }
            }
            try {
                $raw = Get-Content -LiteralPath $agyHooks -Raw -Encoding UTF8
                $null = $raw | ConvertFrom-Json
                if ($raw -match 'antigravity\.ps1') {
                    return [ordered]@{ Installed = $true; Mode = '全局 Hook'; StatusText = '正常 (.gemini/config)' }
                }
                return [ordered]@{ Installed = $false; Mode = '全局 Hook'; StatusText = 'hooks.json 未包含本脚本' }
            }
            catch {
                return [ordered]@{ Installed = $false; Mode = '全局 Hook'; StatusText = 'hooks.json 格式异常' }
            }
        }
        'gemini-cli' {
            $geminiSettings = Join-Path $env:USERPROFILE '.gemini\settings.json'
            if (-not (Test-Path -LiteralPath $geminiSettings -PathType Leaf)) {
                return [ordered]@{ Installed = $false; Mode = '用户级 Hook'; StatusText = '未接入' }
            }
            $raw = Get-Content -LiteralPath $geminiSettings -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            if ($raw -match 'generic-cli\.ps1|watch-notify\.ps1') {
                return [ordered]@{ Installed = $true; Mode = '用户级 Hook'; StatusText = '正常 (.gemini/settings)' }
            }
            return [ordered]@{ Installed = $false; Mode = '用户级 Hook'; StatusText = '未接入' }
        }
        'cursor' {
            $cursorHooks = Join-Path $env:USERPROFILE '.cursor\hooks.json'
            if (-not (Test-Path -LiteralPath $cursorHooks -PathType Leaf)) {
                return [ordered]@{ Installed = $false; Mode = '用户级 Hook'; StatusText = '未接入 (.cursor)' }
            }
            $raw = Get-Content -LiteralPath $cursorHooks -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            if ($raw -match 'generic-cli\.ps1') {
                return [ordered]@{ Installed = $true; Mode = '用户级 Hook'; StatusText = '正常 (.cursor/hooks)' }
            }
            return [ordered]@{ Installed = $false; Mode = '用户级 Hook'; StatusText = '未接入 (.cursor)' }
        }
        'windsurf' {
            $wsHooks = Join-Path $env:USERPROFILE '.codeium\windsurf\hooks.json'
            if (-not (Test-Path -LiteralPath $wsHooks -PathType Leaf)) {
                return [ordered]@{ Installed = $false; Mode = '用户级 Hook'; StatusText = '未接入 (windsurf)' }
            }
            $raw = Get-Content -LiteralPath $wsHooks -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            if ($raw -match 'generic-cli\.ps1') {
                return [ordered]@{ Installed = $true; Mode = '用户级 Hook'; StatusText = '正常 (windsurf/hooks)' }
            }
            return [ordered]@{ Installed = $false; Mode = '用户级 Hook'; StatusText = '未接入 (windsurf)' }
        }
        default {
            return [ordered]@{ Installed = $true; Mode = 'CLI 触发'; StatusText = '可用 (调用 generic-cli.ps1)' }
        }
    }
}

function Get-RegisteredAgents {
    param([System.Collections.IDictionary]$Settings)

    $list = @()
    foreach ($agentId in $Settings.agents.Keys) {
        $cfg = $Settings.agents[$agentId]
        $paths = Resolve-AgentPaths -AgentId $agentId -Settings $Settings
        $health = Test-AgentHookHealth -AgentId $agentId -Settings $Settings
        $stats = Get-AgentTodayStats -LogPath $paths.LogPath

        $list += [ordered]@{
            Id         = $agentId
            Name       = [string]$cfg.name
            Type       = [string]$cfg.type
            Enabled    = [bool]$cfg.enabled
            Installed  = [bool]$health.Installed
            Mode       = $health.Mode
            StatusText = $health.StatusText
            TodaySent  = $stats.TodaySent
            LastEvent  = $stats.LastEvent
            LogPath    = $paths.LogPath
        }
    }
    return $list
}

function Add-CustomAgent {
    param(
        [string]$AgentId,
        [string]$DisplayName,
        [System.Collections.IDictionary]$Settings
    )

    $cleanId = ($AgentId.Trim().ToLowerInvariant() -replace '[^a-z0-9\-_]', '-')
    if ([string]::IsNullOrWhiteSpace($cleanId)) {
        throw '智能体 ID 不能为空，且只能包含字母、数字、连字符或下划线。'
    }
    if ($Settings.agents.Contains($cleanId)) {
        throw "智能体 ID [$cleanId] 已存在。"
    }

    $Settings.agents[$cleanId] = [ordered]@{
        name     = if ([string]::IsNullOrWhiteSpace($DisplayName)) { $cleanId } else { $DisplayName.Trim() }
        type     = 'custom'
        enabled  = $true
        logFile  = "logs\$cleanId.log"
        stateDir = "state\$cleanId"
    }
    Save-WatchSettings -Settings $Settings
    return $cleanId
}

function Set-AgentEnabled {
    param(
        [string]$AgentId,
        [bool]$Enabled,
        [System.Collections.IDictionary]$Settings
    )

    if (-not $Settings.agents.Contains($AgentId)) {
        throw "未找到智能体：$AgentId"
    }
    $Settings.agents[$AgentId].enabled = $Enabled
    Save-WatchSettings -Settings $Settings
}

function Add-AgentFromCatalog {
    param(
        [Parameter(Mandatory = $true)][string]$AgentId,
        [AllowNull()][System.Collections.IDictionary]$Settings = $null
    )

    if ($null -eq $Settings) { $Settings = Get-WatchSettings }
    $entry = Get-AgentCatalog | Where-Object { $_.Id -eq $AgentId } | Select-Object -First 1
    if ($null -eq $entry) {
        throw "目录清单中不存在智能体：$AgentId"
    }

    if (-not $Settings.agents.Contains($AgentId)) {
        $Settings.agents[$AgentId] = [ordered]@{
            name     = $entry.Name
            type     = if ($entry.InstallMode -eq 'auto') { 'builtin' } else { 'catalog' }
            enabled  = $true
            logFile  = "logs\$AgentId.log"
            stateDir = "state\$AgentId"
        }
        Save-WatchSettings -Settings $Settings
    }
    else {
        $Settings.agents[$AgentId].enabled = $true
        Save-WatchSettings -Settings $Settings
    }

    if ($entry.InstallMode -eq 'auto') {
        return Install-AgentHook -AgentId $AgentId -Settings $Settings
    }
    return [ordered]@{
        Success = $true
        Mode    = 'cli'
        Message = "已将 [$($entry.Name)] 加入通知管理，请按下方指引填入其配置或启动参数："
        Snippet = (Get-AgentIntegrationSnippet -AgentId $AgentId)
    }
}

function Remove-CustomAgent {
    param(
        [string]$AgentId,
        [System.Collections.IDictionary]$Settings
    )

    if (-not $Settings.agents.Contains($AgentId)) {
        throw "未找到智能体：$AgentId"
    }
    if ([string]$Settings.agents[$AgentId].type -ne 'custom') {
        throw "内置智能体 [$AgentId] 不支持删除，请使用停用或卸载 Hook 功能。"
    }
    $Settings.agents.Remove($AgentId)
    Save-WatchSettings -Settings $Settings
}

# === 一键自动接入 / 卸载 Hook 核心实现 ===

function Install-AgentHook {
    param(
        [Parameter(Mandatory = $true)][string]$AgentId,
        [AllowNull()][System.Collections.IDictionary]$Settings = $null,
        [AllowNull()][string]$TargetPathOverride = $null
    )

    if ($null -eq $Settings) { $Settings = Get-WatchSettings }
    $root = Get-WorkspaceRoot

    switch ($AgentId) {
        'antigravity' {
            $targetPath = if (-not [string]::IsNullOrWhiteSpace($TargetPathOverride)) { $TargetPathOverride } else { Join-Path $env:USERPROFILE '.gemini\config\hooks.json' }
            $scriptPath = Join-Path $root 'adapters\antigravity.ps1'
            $cmd = "powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$scriptPath`""

            $data = [ordered]@{}
            if (Test-Path -LiteralPath $targetPath -PathType Leaf) {
                $data = ConvertTo-HashtableDeep ((Get-Content -LiteralPath $targetPath -Raw -Encoding UTF8) | ConvertFrom-Json)
            }
            $backup = Backup-ConfigFile -FilePath $targetPath

            $data['ai-watch-notify'] = [ordered]@{
                enabled       = $true
                PreInvocation = @([ordered]@{ type = 'command'; command = $cmd; timeout = 10 })
                PreToolUse    = @([ordered]@{
                    matcher = 'ask_question'
                    hooks   = @([ordered]@{ type = 'command'; command = $cmd; timeout = 20 })
                })
                Stop          = @([ordered]@{ type = 'command'; command = $cmd; timeout = 20 })
            }

            Write-Utf8NoBomFile -FilePath $targetPath -Content ($data | ConvertTo-Json -Depth 10)
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and $Settings.agents.Contains($AgentId)) {
                $Settings.agents[$AgentId].enabled = $true
                Save-WatchSettings -Settings $Settings
            }
            return [ordered]@{ Success = $true; Path = $targetPath; Backup = $backup; Message = 'Antigravity 全局 Hook 已自动合并写入，新开会话即可生效。' }
        }

        'claude-code' {
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and (-not (Test-IsAdministrator))) {
                return [ordered]@{ Success = $false; NeedAdmin = $true; Message = '写入 C:\Program Files\ClaudeCode\managed-settings.json 需要管理员权限。请右键“以管理员身份运行” PowerShell 后重试。' }
            }
            $targetPath = if (-not [string]::IsNullOrWhiteSpace($TargetPathOverride)) { $TargetPathOverride } else { 'C:\Program Files\ClaudeCode\managed-settings.json' }
            $scriptPath = Join-Path $root 'adapters\claude-code.ps1'

            $data = [ordered]@{}
            if (Test-Path -LiteralPath $targetPath -PathType Leaf) {
                $data = ConvertTo-HashtableDeep ((Get-Content -LiteralPath $targetPath -Raw -Encoding UTF8) | ConvertFrom-Json)
            }
            if (-not $data.Contains('hooks') -or $null -eq $data['hooks']) {
                $data['hooks'] = [ordered]@{}
            }
            $backup = Backup-ConfigFile -FilePath $targetPath

            $makeHandler = {
                param([bool]$isAsync, [int]$timeoutSec)
                return [ordered]@{
                    type    = 'command'
                    command = 'powershell.exe'
                    args    = @('-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $scriptPath)
                    async   = $isAsync
                    timeout = $timeoutSec
                }
            }

            $desiredEvents = [ordered]@{
                'UserPromptSubmit' = [ordered]@{ hooks = @((& $makeHandler $false 10)) }
                'PreToolUse'       = [ordered]@{ matcher = 'AskUserQuestion|ExitPlanMode'; hooks = @((& $makeHandler $true 30)) }
                'Stop'             = [ordered]@{ hooks = @((& $makeHandler $false 30)) }
                'StopFailure'      = [ordered]@{ hooks = @((& $makeHandler $true 30)) }
                'Notification'     = [ordered]@{ matcher = 'permission_prompt|agent_needs_input|elicitation_dialog'; hooks = @((& $makeHandler $true 30)) }
            }

            foreach ($ev in $desiredEvents.Keys) {
                $keptGroups = @()
                if ($data['hooks'].Contains($ev) -and $null -ne $data['hooks'][$ev]) {
                    foreach ($grp in @($data['hooks'][$ev])) {
                        $grpJson = ($grp | ConvertTo-Json -Depth 6 -Compress)
                        if ($grpJson -notmatch 'pushover-notify\.ps1|claude-code\.ps1') {
                            $keptGroups += ,$grp
                        }
                    }
                }
                $keptGroups += ,$desiredEvents[$ev]
                $data['hooks'][$ev] = $keptGroups
            }

            Write-Utf8NoBomFile -FilePath $targetPath -Content ($data | ConvertTo-Json -Depth 12)
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and $Settings.agents.Contains($AgentId)) {
                $Settings.agents[$AgentId].enabled = $true
                Save-WatchSettings -Settings $Settings
            }
            return [ordered]@{ Success = $true; Path = $targetPath; Backup = $backup; Message = 'Claude Code 系统托管 Hook 已安全合并写入，新开会话即可生效。' }
        }

        'codex-desktop' {
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and (-not (Test-IsAdministrator))) {
                return [ordered]@{ Success = $false; NeedAdmin = $true; Message = '写入 C:\ProgramData\OpenAI\Codex\ 需要管理员权限。请右键“以管理员身份运行” PowerShell 后重试。' }
            }
            $codexDir = if (-not [string]::IsNullOrWhiteSpace($TargetPathOverride)) { $TargetPathOverride } else { 'C:\ProgramData\OpenAI\Codex' }
            $cfgPath = Join-Path $codexDir 'config.toml'
            $reqPath = Join-Path $codexDir 'requirements.toml'
            $scriptPath = Join-Path $root 'adapters\codex-desktop.ps1'

            # 1. 确保 config.toml 开启 [features] hooks = true
            $cfgBackup = Backup-ConfigFile -FilePath $cfgPath
            $cfgText = if (Test-Path -LiteralPath $cfgPath -PathType Leaf) { Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 } else { '' }
            if ($cfgText -notmatch '(?m)^\s*hooks\s*=\s*true\b') {
                if ($cfgText -match '(?m)^\[features\]\s*$') {
                    $cfgText = [regex]::Replace($cfgText, '(?m)^(\[features\]\s*)$', "`$1`nhooks = true")
                }
                else {
                    $cfgText = ($cfgText.TrimEnd() + "`n`n[features]`nhooks = true`n").TrimStart()
                }
                Write-Utf8NoBomFile -FilePath $cfgPath -Content $cfgText
            }

            # 2. 在 requirements.toml 中以标记块安全合并（若已有旧版脚本则不重复追加）
            $reqBackup = Backup-ConfigFile -FilePath $reqPath
            $reqText = if (Test-Path -LiteralPath $reqPath -PathType Leaf) { Get-Content -LiteralPath $reqPath -Raw -Encoding UTF8 } else { '' }
            $markerPattern = '(?s)# >>> ai-watch-notify start.*?# <<< ai-watch-notify end\r?\n?'
            $cmdLine = "powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$scriptPath`""
            $block = @"
# >>> ai-watch-notify start
[hooks]
windows_managed_dir = 'C:\ProgramData\OpenAI\Codex\managed-hooks'

[[hooks.UserPromptSubmit]]
[[hooks.UserPromptSubmit.hooks]]
type = "command"
command = '$cmdLine'
timeout = 10

[[hooks.PreToolUse]]
matcher = "^request_user_input$"
[[hooks.PreToolUse.hooks]]
type = "command"
command = '$cmdLine'
timeout = 30

[[hooks.PermissionRequest]]
[[hooks.PermissionRequest.hooks]]
type = "command"
command = '$cmdLine'
timeout = 30

[[hooks.Stop]]
[[hooks.Stop.hooks]]
type = "command"
command = '$cmdLine'
timeout = 30
# <<< ai-watch-notify end
"@
            if ($reqText -match $markerPattern) {
                $reqText = [regex]::Replace($reqText, $markerPattern, $block + "`n")
            }
            elseif ($reqText -match 'codex-pushover-notify\.ps1') {
                # 已有旧托管配置（兼容薄壳已自动转发），直接替换为新版路径
                $reqText = $reqText -replace '[^''"]*codex-pushover-notify\.ps1', $scriptPath
            }
            else {
                $reqText = ($reqText.TrimEnd() + "`n`n" + $block + "`n").TrimStart()
            }
            Write-Utf8NoBomFile -FilePath $reqPath -Content $reqText

            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and $Settings.agents.Contains($AgentId)) {
                $Settings.agents[$AgentId].enabled = $true
                Save-WatchSettings -Settings $Settings
            }
            return [ordered]@{ Success = $true; Path = $reqPath; Backup = $reqBackup; Message = 'Codex Desktop 系统托管 Hook 已安全合并写入，重启 Codex Desktop 生效。' }
        }

        'gemini-cli' {
            $targetPath = if (-not [string]::IsNullOrWhiteSpace($TargetPathOverride)) { $TargetPathOverride } else { Join-Path $env:USERPROFILE '.gemini\settings.json' }
            $scriptPath = Join-Path $root 'adapters\generic-cli.ps1'
            $cmdDone = "powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$scriptPath`" -AgentId gemini-cli -Status completed -Goal `"Gemini CLI 任务已完成`""
            $cmdNotify = "powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$scriptPath`" -AgentId gemini-cli -Status input -Goal `"Gemini CLI 等待处理`" -Urgent"

            $data = [ordered]@{}
            if (Test-Path -LiteralPath $targetPath -PathType Leaf) {
                $data = ConvertTo-HashtableDeep ((Get-Content -LiteralPath $targetPath -Raw -Encoding UTF8) | ConvertFrom-Json)
            }
            if (-not $data.Contains('hooks') -or $null -eq $data['hooks']) {
                $data['hooks'] = [ordered]@{}
            }
            $backup = Backup-ConfigFile -FilePath $targetPath

            $desired = [ordered]@{
                'AfterAgent'   = [ordered]@{ hooks = @([ordered]@{ type = 'command'; command = $cmdDone; timeout = 20 }) }
                'Notification' = [ordered]@{ hooks = @([ordered]@{ type = 'command'; command = $cmdNotify; timeout = 20 }) }
            }
            foreach ($ev in $desired.Keys) {
                $kept = @()
                if ($data['hooks'].Contains($ev) -and $null -ne $data['hooks'][$ev]) {
                    foreach ($grp in @($data['hooks'][$ev])) {
                        if (($grp | ConvertTo-Json -Depth 6 -Compress) -notmatch 'generic-cli\.ps1') {
                            $kept += ,$grp
                        }
                    }
                }
                $kept += ,$desired[$ev]
                $data['hooks'][$ev] = $kept
            }

            Write-Utf8NoBomFile -FilePath $targetPath -Content ($data | ConvertTo-Json -Depth 12)
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and $Settings.agents.Contains($AgentId)) {
                $Settings.agents[$AgentId].enabled = $true
                Save-WatchSettings -Settings $Settings
            }
            return [ordered]@{ Success = $true; Path = $targetPath; Backup = $backup; Message = 'Gemini CLI 用户级 Hook 已安全合并写入，新开会话即可生效。' }
        }

        'cursor' {
            $targetPath = if (-not [string]::IsNullOrWhiteSpace($TargetPathOverride)) { $TargetPathOverride } else { Join-Path $env:USERPROFILE '.cursor\hooks.json' }
            $scriptPath = Join-Path $root 'adapters\generic-cli.ps1'
            $cmdDone = "powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$scriptPath`" -AgentId cursor -Status completed -Goal `"Cursor 任务已完成`""

            $data = [ordered]@{ version = 1; hooks = [ordered]@{} }
            if (Test-Path -LiteralPath $targetPath -PathType Leaf) {
                $data = ConvertTo-HashtableDeep ((Get-Content -LiteralPath $targetPath -Raw -Encoding UTF8) | ConvertFrom-Json)
            }
            if (-not $data.Contains('version')) { $data['version'] = 1 }
            if (-not $data.Contains('hooks') -or $null -eq $data['hooks']) { $data['hooks'] = [ordered]@{} }
            $backup = Backup-ConfigFile -FilePath $targetPath

            $kept = @()
            if ($data['hooks'].Contains('stop') -and $null -ne $data['hooks']['stop']) {
                foreach ($item in @($data['hooks']['stop'])) {
                    if (($item | ConvertTo-Json -Depth 4 -Compress) -notmatch 'generic-cli\.ps1') {
                        $kept += ,$item
                    }
                }
            }
            $kept += ,[ordered]@{ command = $cmdDone }
            $data['hooks']['stop'] = $kept

            Write-Utf8NoBomFile -FilePath $targetPath -Content ($data | ConvertTo-Json -Depth 10)
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and $Settings.agents.Contains($AgentId)) {
                $Settings.agents[$AgentId].enabled = $true
                Save-WatchSettings -Settings $Settings
            }
            return [ordered]@{ Success = $true; Path = $targetPath; Backup = $backup; Message = 'Cursor 全局 Hook (~/.cursor/hooks.json) 已自动合并写入，重启 Cursor 生效。' }
        }

        'windsurf' {
            $targetPath = if (-not [string]::IsNullOrWhiteSpace($TargetPathOverride)) { $TargetPathOverride } else { Join-Path $env:USERPROFILE '.codeium\windsurf\hooks.json' }
            $scriptPath = Join-Path $root 'adapters\generic-cli.ps1'
            $cmdDone = "powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$scriptPath`" -AgentId windsurf -Status completed -Goal `"Windsurf 任务已完成`""

            $data = [ordered]@{ hooks = [ordered]@{} }
            if (Test-Path -LiteralPath $targetPath -PathType Leaf) {
                $data = ConvertTo-HashtableDeep ((Get-Content -LiteralPath $targetPath -Raw -Encoding UTF8) | ConvertFrom-Json)
            }
            if (-not $data.Contains('hooks') -or $null -eq $data['hooks']) { $data['hooks'] = [ordered]@{} }
            $backup = Backup-ConfigFile -FilePath $targetPath

            $kept = @()
            if ($data['hooks'].Contains('post_cascade_response') -and $null -ne $data['hooks']['post_cascade_response']) {
                foreach ($item in @($data['hooks']['post_cascade_response'])) {
                    if (($item | ConvertTo-Json -Depth 4 -Compress) -notmatch 'generic-cli\.ps1') {
                        $kept += ,$item
                    }
                }
            }
            $kept += ,[ordered]@{ command = $cmdDone; show_output = $false }
            $data['hooks']['post_cascade_response'] = $kept

            Write-Utf8NoBomFile -FilePath $targetPath -Content ($data | ConvertTo-Json -Depth 10)
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and $Settings.agents.Contains($AgentId)) {
                $Settings.agents[$AgentId].enabled = $true
                Save-WatchSettings -Settings $Settings
            }
            return [ordered]@{ Success = $true; Path = $targetPath; Backup = $backup; Message = 'Windsurf 全局 Hook 已自动合并写入，重启 Windsurf 生效。' }
        }

        default {
            return [ordered]@{ Success = $false; Message = "自定义智能体 [$AgentId] 无固定外部配置路径，请使用菜单 [查看接入命令] 复制命令行接入。" }
        }
    }
}

function Uninstall-AgentHook {
    param(
        [Parameter(Mandatory = $true)][string]$AgentId,
        [AllowNull()][System.Collections.IDictionary]$Settings = $null,
        [AllowNull()][string]$TargetPathOverride = $null
    )

    if ($null -eq $Settings) { $Settings = Get-WatchSettings }

    switch ($AgentId) {
        'antigravity' {
            $targetPath = if (-not [string]::IsNullOrWhiteSpace($TargetPathOverride)) { $TargetPathOverride } else { Join-Path $env:USERPROFILE '.gemini\config\hooks.json' }
            if (-not (Test-Path -LiteralPath $targetPath -PathType Leaf)) {
                return [ordered]@{ Success = $true; Message = 'hooks.json 不存在，无需卸载。' }
            }
            $backup = Backup-ConfigFile -FilePath $targetPath
            $data = ConvertTo-HashtableDeep ((Get-Content -LiteralPath $targetPath -Raw -Encoding UTF8) | ConvertFrom-Json)
            if ($data.Contains('ai-watch-notify')) { $data.Remove('ai-watch-notify') }
            Write-Utf8NoBomFile -FilePath $targetPath -Content ($data | ConvertTo-Json -Depth 10)
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and $Settings.agents.Contains($AgentId)) {
                $Settings.agents[$AgentId].enabled = $false
                Save-WatchSettings -Settings $Settings
            }
            return [ordered]@{ Success = $true; Path = $targetPath; Backup = $backup; Message = '已从 Antigravity hooks.json 移除 ai-watch-notify。' }
        }

        'claude-code' {
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and (-not (Test-IsAdministrator))) {
                return [ordered]@{ Success = $false; NeedAdmin = $true; Message = '修改 C:\Program Files\ClaudeCode\managed-settings.json 需要管理员权限。' }
            }
            $targetPath = if (-not [string]::IsNullOrWhiteSpace($TargetPathOverride)) { $TargetPathOverride } else { 'C:\Program Files\ClaudeCode\managed-settings.json' }
            if (-not (Test-Path -LiteralPath $targetPath -PathType Leaf)) {
                return [ordered]@{ Success = $true; Message = '托管文件不存在，无需卸载。' }
            }
            $backup = Backup-ConfigFile -FilePath $targetPath
            $data = ConvertTo-HashtableDeep ((Get-Content -LiteralPath $targetPath -Raw -Encoding UTF8) | ConvertFrom-Json)
            if ($data.Contains('hooks') -and $null -ne $data['hooks']) {
                foreach ($ev in @($data['hooks'].Keys)) {
                    $kept = @()
                    foreach ($grp in @($data['hooks'][$ev])) {
                        if (($grp | ConvertTo-Json -Depth 6 -Compress) -notmatch 'pushover-notify\.ps1|claude-code\.ps1') {
                            $kept += ,$grp
                        }
                    }
                    if ($kept.Count -gt 0) { $data['hooks'][$ev] = $kept } else { $data['hooks'].Remove($ev) }
                }
            }
            Write-Utf8NoBomFile -FilePath $targetPath -Content ($data | ConvertTo-Json -Depth 12)
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and $Settings.agents.Contains($AgentId)) {
                $Settings.agents[$AgentId].enabled = $false
                Save-WatchSettings -Settings $Settings
            }
            return [ordered]@{ Success = $true; Path = $targetPath; Backup = $backup; Message = '已从 Claude Code 托管配置中移除本工具 Hook。' }
        }

        'codex-desktop' {
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and (-not (Test-IsAdministrator))) {
                return [ordered]@{ Success = $false; NeedAdmin = $true; Message = '修改 C:\ProgramData\OpenAI\Codex\requirements.toml 需要管理员权限。' }
            }
            $codexDir = if (-not [string]::IsNullOrWhiteSpace($TargetPathOverride)) { $TargetPathOverride } else { 'C:\ProgramData\OpenAI\Codex' }
            $reqPath = Join-Path $codexDir 'requirements.toml'
            if (-not (Test-Path -LiteralPath $reqPath -PathType Leaf)) {
                return [ordered]@{ Success = $true; Message = 'requirements.toml 不存在，无需卸载。' }
            }
            $backup = Backup-ConfigFile -FilePath $reqPath
            $reqText = Get-Content -LiteralPath $reqPath -Raw -Encoding UTF8
            $markerPattern = '(?s)# >>> ai-watch-notify start.*?# <<< ai-watch-notify end\r?\n?'
            if ($reqText -match $markerPattern) {
                $reqText = [regex]::Replace($reqText, $markerPattern, '')
                Write-Utf8NoBomFile -FilePath $reqPath -Content $reqText
            }
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and $Settings.agents.Contains($AgentId)) {
                $Settings.agents[$AgentId].enabled = $false
                Save-WatchSettings -Settings $Settings
            }
            return [ordered]@{ Success = $true; Path = $reqPath; Backup = $backup; Message = '已移除 Codex 托管标记块并停用通知。' }
        }

        'gemini-cli' {
            $targetPath = if (-not [string]::IsNullOrWhiteSpace($TargetPathOverride)) { $TargetPathOverride } else { Join-Path $env:USERPROFILE '.gemini\settings.json' }
            if (-not (Test-Path -LiteralPath $targetPath -PathType Leaf)) {
                return [ordered]@{ Success = $true; Message = 'settings.json 不存在，无需卸载。' }
            }
            $backup = Backup-ConfigFile -FilePath $targetPath
            $data = ConvertTo-HashtableDeep ((Get-Content -LiteralPath $targetPath -Raw -Encoding UTF8) | ConvertFrom-Json)
            if ($data.Contains('hooks') -and $null -ne $data['hooks']) {
                foreach ($ev in @($data['hooks'].Keys)) {
                    $kept = @()
                    foreach ($grp in @($data['hooks'][$ev])) {
                        if (($grp | ConvertTo-Json -Depth 6 -Compress) -notmatch 'generic-cli\.ps1') {
                            $kept += ,$grp
                        }
                    }
                    if ($kept.Count -gt 0) { $data['hooks'][$ev] = $kept } else { $data['hooks'].Remove($ev) }
                }
            }
            Write-Utf8NoBomFile -FilePath $targetPath -Content ($data | ConvertTo-Json -Depth 12)
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and $Settings.agents.Contains($AgentId)) {
                $Settings.agents[$AgentId].enabled = $false
                Save-WatchSettings -Settings $Settings
            }
            return [ordered]@{ Success = $true; Path = $targetPath; Backup = $backup; Message = '已从 Gemini CLI settings.json 移除本工具 Hook。' }
        }

        'cursor' {
            $targetPath = if (-not [string]::IsNullOrWhiteSpace($TargetPathOverride)) { $TargetPathOverride } else { Join-Path $env:USERPROFILE '.cursor\hooks.json' }
            if (-not (Test-Path -LiteralPath $targetPath -PathType Leaf)) {
                return [ordered]@{ Success = $true; Message = '~/.cursor/hooks.json 不存在，无需卸载。' }
            }
            $backup = Backup-ConfigFile -FilePath $targetPath
            $data = ConvertTo-HashtableDeep ((Get-Content -LiteralPath $targetPath -Raw -Encoding UTF8) | ConvertFrom-Json)
            if ($data.Contains('hooks') -and $null -ne $data['hooks'] -and $data['hooks'].Contains('stop')) {
                $kept = @()
                foreach ($item in @($data['hooks']['stop'])) {
                    if (($item | ConvertTo-Json -Depth 4 -Compress) -notmatch 'generic-cli\.ps1') { $kept += ,$item }
                }
                if ($kept.Count -gt 0) { $data['hooks']['stop'] = $kept } else { $data['hooks'].Remove('stop') }
            }
            Write-Utf8NoBomFile -FilePath $targetPath -Content ($data | ConvertTo-Json -Depth 10)
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and $Settings.agents.Contains($AgentId)) {
                $Settings.agents[$AgentId].enabled = $false
                Save-WatchSettings -Settings $Settings
            }
            return [ordered]@{ Success = $true; Path = $targetPath; Backup = $backup; Message = '已从 Cursor hooks.json 移除本工具条目。' }
        }

        'windsurf' {
            $targetPath = if (-not [string]::IsNullOrWhiteSpace($TargetPathOverride)) { $TargetPathOverride } else { Join-Path $env:USERPROFILE '.codeium\windsurf\hooks.json' }
            if (-not (Test-Path -LiteralPath $targetPath -PathType Leaf)) {
                return [ordered]@{ Success = $true; Message = 'windsurf/hooks.json 不存在，无需卸载。' }
            }
            $backup = Backup-ConfigFile -FilePath $targetPath
            $data = ConvertTo-HashtableDeep ((Get-Content -LiteralPath $targetPath -Raw -Encoding UTF8) | ConvertFrom-Json)
            if ($data.Contains('hooks') -and $null -ne $data['hooks'] -and $data['hooks'].Contains('post_cascade_response')) {
                $kept = @()
                foreach ($item in @($data['hooks']['post_cascade_response'])) {
                    if (($item | ConvertTo-Json -Depth 4 -Compress) -notmatch 'generic-cli\.ps1') { $kept += ,$item }
                }
                if ($kept.Count -gt 0) { $data['hooks']['post_cascade_response'] = $kept } else { $data['hooks'].Remove('post_cascade_response') }
            }
            Write-Utf8NoBomFile -FilePath $targetPath -Content ($data | ConvertTo-Json -Depth 10)
            if ([string]::IsNullOrWhiteSpace($TargetPathOverride) -and $Settings.agents.Contains($AgentId)) {
                $Settings.agents[$AgentId].enabled = $false
                Save-WatchSettings -Settings $Settings
            }
            return [ordered]@{ Success = $true; Path = $targetPath; Backup = $backup; Message = '已从 Windsurf hooks.json 移除本工具条目。' }
        }

        default {
            return [ordered]@{ Success = $false; Message = "自定义智能体 [$AgentId] 请直接使用删除或停用功能。" }
        }
    }
}

function Get-AgentIntegrationSnippet {
    param([string]$AgentId)

    $root = Get-WorkspaceRoot
    $genericPath = Join-Path $root 'adapters\generic-cli.ps1'

    switch ($AgentId) {
        'claude-code' {
            $scriptPath = Join-Path $root 'adapters\claude-code.ps1'
            return @"
# Claude Code 系统托管配置路径（可用菜单“一键自动接入”，需管理员权限）：
# C:\Program Files\ClaudeCode\managed-settings.json
# 适配器路径：
$scriptPath
"@
        }
        'codex-desktop' {
            $scriptPath = Join-Path $root 'adapters\codex-desktop.ps1'
            return @"
# Codex Desktop 系统托管配置路径（可用菜单“一键自动接入”，需管理员权限）：
# C:\ProgramData\OpenAI\Codex\config.toml & requirements.toml
# 适配器路径：
$scriptPath
"@
        }
        'antigravity' {
            $scriptPath = Join-Path $root 'adapters\antigravity.ps1'
            return @"
# Antigravity 全局 Hook 路径（可用菜单“一键自动接入”，无需管理员权限）：
# $env:USERPROFILE\.gemini\config\hooks.json
# 适配器路径：
$scriptPath
"@
        }
        'gemini-cli' {
            return @"
# Gemini CLI 用户级 Hook 路径（可用菜单“一键自动接入”，无需管理员权限）：
# $env:USERPROFILE\.gemini\settings.json
"@
        }
        'aider' {
            return @"
# Aider 支持原生 --notifications-command，启动时加上（或写入 ~/.aider.conf.yml）：
aider --notifications --notifications-command "powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$genericPath`" -AgentId aider -Status completed -Goal `"Aider 任务已完成`""
"@
        }
        'cursor' {
            return @"
# Cursor 全局 Hook 路径（支持在目录清单中一键自动写入）：
# $env:USERPROFILE\.cursor\hooks.json
"@
        }
        'windsurf' {
            return @"
# Windsurf 全局 Hook 路径（支持在目录清单中一键自动写入）：
# $env:USERPROFILE\.codeium\windsurf\hooks.json
"@
        }
        default {
            return @"
# 在任意智能体 Hook 或脚本结束时调用以下命令即可触发手表通知：
powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$genericPath" -AgentId "$AgentId" -Status completed -Project "项目名" -Goal "任务摘要"

# 需要人工介入/报错时（会触发高优先级震动，不受安静时段屏蔽）：
powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$genericPath" -AgentId "$AgentId" -Status choice -Project "项目名" -Goal "等待确认" -Urgent
"@
        }
    }
}

Export-ModuleMember -Function *
