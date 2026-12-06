# AI Watch Notify - 共享核心模块（兼容 Windows PowerShell 5.1）
Set-StrictMode -Version Latest

function Get-WorkspaceRoot {
    return (Split-Path -Parent $PSScriptRoot)
}

function Get-DefaultSettings {
    return [ordered]@{
        version                  = 2
        activeProvider           = 'bark'
        fallbackToLegacyPushover = $true
        watch                    = [ordered]@{
            maxMessageLength   = 260
            maxGoalStorageLen  = 260
            maxWatchGoalLength = 28
            projectNameMaxLen  = 24
        }
        filters                  = [ordered]@{
            minDurationSeconds = 0
            dedupEnabled       = $true
            quietHours         = [ordered]@{
                enabled = $false
                start   = '23:00'
                end     = '08:00'
            }
        }
        maintenance              = [ordered]@{
            logRetentionDays   = 30
            stateRetentionDays = 7
        }
        providers                = [ordered]@{
            bark     = [ordered]@{
                serverUrl   = 'https://api.day.app'
                group       = 'AI-Watch'
                sound       = ''
                urgentLevel = 'timeSensitive'
                normalLevel = 'timeSensitive'
                timeoutSec  = 15
            }
            pushover = [ordered]@{
                endpoint        = 'https://api.pushover.net/1/messages.json'
                usePriority     = $false
                urgentPriority  = 1
                normalPriority  = 0
                timeoutSec      = 15
            }
            pushplus = [ordered]@{
                endpoint   = 'https://www.pushplus.plus/send'
                template   = 'txt'
                channel    = 'wechat'
                timeoutSec = 15
            }
            ntfy     = [ordered]@{
                serverUrl      = 'https://ntfy.sh'
                urgentPriority = 4
                normalPriority = 3
                timeoutSec     = 15
            }
            webhook  = [ordered]@{
                method     = 'POST'
                timeoutSec = 15
            }
        }
        projectAliases           = [ordered]@{}
        agents                   = [ordered]@{
            'claude-code'   = [ordered]@{
                name    = 'Claude Code'
                type    = 'builtin'
                enabled = $true
                logFile = 'claude-pushover\logs\pushover-notify.log'
                stateDir = 'claude-pushover\state'
            }
            'codex-desktop' = [ordered]@{
                name    = 'Codex Desktop'
                type    = 'builtin'
                enabled = $true
                logFile = 'codex-pushover\logs\codex-pushover-notify.log'
                stateDir = 'codex-pushover\state'
            }
            'antigravity'   = [ordered]@{
                name    = 'Antigravity'
                type    = 'builtin'
                enabled = $true
                logFile = 'logs\antigravity.log'
                stateDir = 'state\antigravity'
            }
            'gemini-cli'    = [ordered]@{
                name    = 'Gemini CLI'
                type    = 'builtin'
                enabled = $false
                logFile = 'logs\gemini-cli.log'
                stateDir = 'state\gemini-cli'
            }
        }
    }
}

function ConvertTo-HashtableDeep {
    param([AllowNull()][object]$InputObject)

    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [System.Collections.IDictionary]) {
        $ht = [ordered]@{}
        foreach ($k in $InputObject.Keys) {
            $ht[$k] = ConvertTo-HashtableDeep $InputObject[$k]
        }
        return $ht
    }
    if ($InputObject -is [PSCustomObject]) {
        $ht = [ordered]@{}
        foreach ($prop in $InputObject.PSObject.Properties) {
            $ht[$prop.Name] = ConvertTo-HashtableDeep $prop.Value
        }
        return $ht
    }
    if ($InputObject -is [System.Collections.IEnumerable] -and -not ($InputObject -is [string])) {
        $list = @()
        foreach ($item in $InputObject) {
            $list += ,(ConvertTo-HashtableDeep $item)
        }
        return $list
    }
    return $InputObject
}

function Merge-HashtableDeep {
    param(
        [System.Collections.IDictionary]$Base,
        [AllowNull()][System.Collections.IDictionary]$Override
    )

    $result = ConvertTo-HashtableDeep $Base
    if ($null -eq $Override) { return $result }

    foreach ($key in $Override.Keys) {
        if ($result.Contains($key) -and ($result[$key] -is [System.Collections.IDictionary]) -and ($Override[$key] -is [System.Collections.IDictionary])) {
            $result[$key] = Merge-HashtableDeep -Base $result[$key] -Override $Override[$key]
        }
        else {
            $result[$key] = ConvertTo-HashtableDeep $Override[$key]
        }
    }
    return $result
}

function Get-SettingsPath {
    return Join-Path (Get-WorkspaceRoot) 'config\settings.json'
}

function Get-SecretsPath {
    return Join-Path (Get-WorkspaceRoot) 'config\secrets.json'
}

function Get-LegacyPushoverConfigPath {
    return Join-Path (Get-WorkspaceRoot) 'claude-pushover\pushover-config.json'
}

function Get-WatchSettings {
    $defaults = Get-DefaultSettings
    $path = Get-SettingsPath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return $defaults
    }
    try {
        $raw = (Get-Content -LiteralPath $path -Raw -Encoding UTF8) | ConvertFrom-Json
        $override = ConvertTo-HashtableDeep $raw
        return Merge-HashtableDeep -Base $defaults -Override $override
    }
    catch {
        return $defaults
    }
}

function Save-WatchSettings {
    param([System.Collections.IDictionary]$Settings)

    $path = Get-SettingsPath
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $json = $Settings | ConvertTo-Json -Depth 10
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($path, $json, $utf8NoBom)
}

function Get-WatchSecrets {
    $secrets = [ordered]@{
        bark     = [ordered]@{ deviceKey = ''; serverUrl = '' }
        pushplus = [ordered]@{ token = '' }
        ntfy     = [ordered]@{ topic = ''; serverUrl = ''; token = '' }
        pushover = [ordered]@{ enabled = $true; token = ''; user = '' }
        webhook  = [ordered]@{ url = ''; authHeader = '' }
    }

    $path = Get-SecretsPath
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        try {
            $parsed = ConvertTo-HashtableDeep ((Get-Content -LiteralPath $path -Raw -Encoding UTF8) | ConvertFrom-Json)
            $secrets = Merge-HashtableDeep -Base $secrets -Override $parsed
        }
        catch {
            # 忽略损坏的 secrets.json，由调用方判定未配置
        }
    }

    # 兼容读取原有 claude-pushover/pushover-config.json，确保无缝迁移
    $legacyPath = Get-LegacyPushoverConfigPath
    if ([string]::IsNullOrWhiteSpace([string]$secrets.pushover.token) -and (Test-Path -LiteralPath $legacyPath -PathType Leaf)) {
        try {
            $legacy = (Get-Content -LiteralPath $legacyPath -Raw -Encoding UTF8) | ConvertFrom-Json
            if ($null -ne $legacy.PSObject.Properties['enabled']) {
                $secrets.pushover.enabled = [bool]$legacy.enabled
            }
            $legacyToken = [string](Get-FirstValue -InputObject $legacy -Names @('token', 'app_token', 'appToken'))
            $legacyUser = [string](Get-FirstValue -InputObject $legacy -Names @('user', 'user_key', 'userKey'))
            if (-not [string]::IsNullOrWhiteSpace($legacyToken)) { $secrets.pushover.token = $legacyToken }
            if (-not [string]::IsNullOrWhiteSpace($legacyUser)) { $secrets.pushover.user = $legacyUser }
        }
        catch {
            # 忽略
        }
    }

    return $secrets
}

function Save-WatchSecrets {
    param([System.Collections.IDictionary]$Secrets)

    $path = Get-SecretsPath
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $json = $Secrets | ConvertTo-Json -Depth 6
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($path, $json, $utf8NoBom)
}

function Get-KnownSecretValues {
    param([AllowNull()][System.Collections.IDictionary]$Secrets)

    $values = @()
    if ($null -eq $Secrets) { return $values }

    foreach ($candidate in @(
        $Secrets.bark.deviceKey,
        $Secrets.pushplus.token,
        $Secrets.ntfy.token,
        $Secrets.pushover.token,
        $Secrets.pushover.user,
        $Secrets.webhook.authHeader
    )) {
        $str = [string]$candidate
        if (-not [string]::IsNullOrWhiteSpace($str) -and $str -notmatch '^(YOUR_|PUSHOVER_|BARK_|PUSHPLUS_|NTFY_)') {
            $values += $str
        }
    }
    return $values
}

function Protect-Text {
    param(
        [AllowNull()][object]$Value,
        [AllowNull()][string[]]$KnownSecrets
    )

    if ($null -eq $Value) { return '' }
    $text = [string]$Value

    foreach ($secret in @($KnownSecrets)) {
        if (-not [string]::IsNullOrWhiteSpace($secret)) {
            $text = $text.Replace($secret, '[REDACTED]')
        }
    }

    $text = [regex]::Replace($text, '(?s)```.*?```', '')
    $text = [regex]::Replace($text, '(?i)(api[_ -]?key|password|passwd|pwd|access[_ -]?token|refresh[_ -]?token|app[_ -]?token|user[_ -]?key|device[_ -]?key|token|secret|authorization)\s*[=:]\s*["'']?[^\s,"'';]+', '$1=[REDACTED]')
    $text = [regex]::Replace($text, '(?i)\bBearer\s+[A-Za-z0-9._~+/=-]+', 'Bearer [REDACTED]')
    $text = [regex]::Replace($text, '(?i)\b(sk|pk|ghp|github_pat|xox[baprs]|AIza)[-_][A-Za-z0-9_-]{12,}\b', '[REDACTED_KEY]')
    $text = [regex]::Replace($text, '\s+', ' ').Trim()
    return $text
}

function Protect-MultilineText {
    param(
        [AllowNull()][object]$Value,
        [AllowNull()][string[]]$KnownSecrets
    )

    if ($null -eq $Value) { return '' }
    $rawText = [regex]::Replace([string]$Value, '(?s)```.*?```', '')
    $safeLines = @()
    foreach ($line in ($rawText -split "`r?`n")) {
        $safeLine = Protect-Text -Value $line -KnownSecrets $KnownSecrets
        if (-not [string]::IsNullOrWhiteSpace($safeLine)) {
            $safeLines += $safeLine
        }
    }
    return ($safeLines -join "`n")
}

function Limit-Text {
    param(
        [AllowNull()][string]$Text,
        [int]$MaximumLength = 260,
        [string]$Fallback = '无可用摘要'
    )

    if ([string]::IsNullOrWhiteSpace($Text)) { return $Fallback }
    if ($Text.Length -le $MaximumLength) { return $Text }
    return $Text.Substring(0, [math]::Max(1, $MaximumLength - 1)).TrimEnd() + '…'
}

function Get-FirstValue {
    param(
        [AllowNull()][object]$InputObject,
        [string[]]$Names
    )

    if ($null -eq $InputObject) { return $null }
    foreach ($name in $Names) {
        $property = $InputObject.PSObject.Properties[$name]
        if ($null -ne $property -and $null -ne $property.Value -and -not [string]::IsNullOrWhiteSpace([string]$property.Value)) {
            return $property.Value
        }
    }
    return $null
}

function Get-NestedValue {
    param(
        [AllowNull()][object]$InputObject,
        [string[][]]$Paths
    )

    foreach ($path in $Paths) {
        $current = $InputObject
        foreach ($segment in $path) {
            if ($null -eq $current) { break }
            $property = $current.PSObject.Properties[$segment]
            if ($null -eq $property) {
                $current = $null
                break
            }
            $current = $property.Value
        }
        if ($null -ne $current -and -not [string]::IsNullOrWhiteSpace([string]$current)) {
            return $current
        }
    }
    return $null
}

function Get-TaskGoal {
    param(
        [AllowNull()][object]$Prompt,
        [AllowNull()][string[]]$KnownSecrets,
        [int]$MaxLength = 260
    )

    if ($null -eq $Prompt -or [string]::IsNullOrWhiteSpace([string]$Prompt)) {
        return '未识别任务目标'
    }

    $rawPrompt = [regex]::Replace([string]$Prompt, '(?s)```.*?```', '')
    $goalParts = @()
    $sectionItems = @{ '保留' = @(); '忽略' = @() }
    $currentSection = $null

    foreach ($rawLine in ($rawPrompt -split "`r?`n")) {
        $line = Protect-Text -Value $rawLine -KnownSecrets $KnownSecrets
        $line = [regex]::Replace($line, '^[#>*\-\d.、\s]+', '').Trim()
        if ([string]::IsNullOrWhiteSpace($line)) { continue }

        if ($line -match '^(?:例如|比如|如|建议设计|优化)\s*[:：]?$') {
            $currentSection = $null
            continue
        }
        if ($line -match '^(?:任务目标|目标)\s*[:：]\s*(.+)$') {
            $line = $Matches[1].Trim()
        }
        if ($line -match '^(保留|忽略)\s*[:：]\s*(.*)$') {
            $currentSection = $Matches[1]
            $inlineItem = $Matches[2].Trim()
            if (-not [string]::IsNullOrWhiteSpace($inlineItem)) {
                $sectionItems[$currentSection] += $inlineItem
            }
            continue
        }
        if ($line -match '^[^:：]{1,12}[:：]') {
            $currentSection = $null
        }

        if (-not [string]::IsNullOrWhiteSpace($currentSection)) {
            if ($sectionItems[$currentSection] -notcontains $line) {
                $sectionItems[$currentSection] += $line
            }
        }
        elseif ($goalParts -notcontains $line) {
            $goalParts += $line
        }
    }

    foreach ($sectionName in @('保留', '忽略')) {
        if ($sectionItems[$sectionName].Count -gt 0) {
            $goalParts += ('{0}：{1}' -f $sectionName, ($sectionItems[$sectionName] -join '、'))
        }
    }

    if ($goalParts.Count -eq 0) { return '未识别任务目标' }

    $candidate = ($goalParts -join '；')
    $candidate = [regex]::Replace($candidate, '[。；;]+(?=；)', '；')
    $candidate = [regex]::Replace($candidate, '[；;]{2,}', '；').Trim('；', ';', ' ')
    return Limit-Text -Text $candidate -MaximumLength $MaxLength -Fallback '未识别任务目标'
}

function Get-WatchTaskGoal {
    param(
        [AllowNull()][string]$TaskGoal,
        [int]$MaximumWatchGoalLength = 28
    )

    if ([string]::IsNullOrWhiteSpace($TaskGoal)) { return '未识别任务目标' }

    $parts = @($TaskGoal -split '[；;]' | ForEach-Object { $_.Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $candidate = ''
    foreach ($part in $parts) {
        $combined = if ([string]::IsNullOrWhiteSpace($candidate)) { $part } else { "$candidate；$part" }
        if ($combined.Length -gt $MaximumWatchGoalLength) { break }
        $candidate = $combined
    }

    if ([string]::IsNullOrWhiteSpace($candidate)) {
        $candidate = $TaskGoal
    }
    if ($candidate.Length -lt $TaskGoal.Length -and $candidate.Length -lt $MaximumWatchGoalLength) {
        $candidate += '…'
    }
    return Limit-Text -Text $candidate -MaximumLength $MaximumWatchGoalLength -Fallback '未识别任务目标'
}

function Get-FollowUpAction {
    param(
        [AllowNull()][object]$AssistantMessage,
        [AllowNull()][string[]]$KnownSecrets
    )

    if ($null -eq $AssistantMessage) { return '' }
    $rawText = [regex]::Replace([string]$AssistantMessage, '(?s)```.*?```', '')
    foreach ($rawLine in ($rawText -split "`r?`n")) {
        $line = Protect-Text -Value $rawLine -KnownSecrets $KnownSecrets
        $line = [regex]::Replace($line, '^[#>*\-\d.、\s]+', '').Trim()
        if ([string]::IsNullOrWhiteSpace($line) -or $line -match '(无需|不需要|不必|没有).{0,8}(操作|处理|确认|后续)') {
            continue
        }
        if ($line -match '^(?:后续(?:操作)?|下一步|操作提醒)\s*[:：]\s*(.+)$') {
            return Limit-Text -Text $Matches[1].Trim() -MaximumLength 60 -Fallback ''
        }
        if ($line -match '^(?:请|请你|需要你).*(?:确认|核对|部署|测试|验证|检查|重启|运行|执行|填写|输入|授权|选择|查看|重试)') {
            return Limit-Text -Text $line -MaximumLength 60 -Fallback ''
        }
    }
    return ''
}

function Get-AgentDisplayProfile {
    param(
        [string]$AgentId,
        [AllowNull()][System.Collections.IDictionary]$Settings = $null
    )

    $iconBase = 'https://cdn.jsdelivr.net/gh/Dabuguo9jiaru/ai-watch-notify@main/assets/icons'
    $iconVer = '?v=2.2.1'
    $catalogIcons = @{
        'claude-code'    = @{ Badge = '🟠'; IconUrl = "$iconBase/claude-code.png$iconVer" }
        'codex-desktop'  = @{ Badge = '🟢'; IconUrl = "$iconBase/codex-desktop.png$iconVer" }
        'antigravity'    = @{ Badge = '🚀'; IconUrl = "$iconBase/antigravity.png$iconVer" }
        'gemini-cli'     = @{ Badge = '✨'; IconUrl = "$iconBase/gemini-cli.png$iconVer" }
        'cursor'         = @{ Badge = '⚡'; IconUrl = "$iconBase/cursor.png$iconVer" }
        'windsurf'       = @{ Badge = '🌊'; IconUrl = "$iconBase/windsurf.png$iconVer" }
        'opencode'       = @{ Badge = '💻'; IconUrl = "$iconBase/opencode.png$iconVer" }
        'aider'          = @{ Badge = '🛠️'; IconUrl = "$iconBase/aider.png$iconVer" }
        'cline'          = @{ Badge = '🧩'; IconUrl = "$iconBase/cline.png$iconVer" }
        'trae'           = @{ Badge = '🔷'; IconUrl = "$iconBase/trae.png$iconVer" }
        'github-copilot' = @{ Badge = '🐙'; IconUrl = "$iconBase/github-copilot.png$iconVer" }
        'kiro'           = @{ Badge = '👻'; IconUrl = "$iconBase/kiro.png$iconVer" }
    }

    $badge = '🤖'
    $iconUrl = ''
    if ($catalogIcons.ContainsKey($AgentId)) {
        $badge = $catalogIcons[$AgentId].Badge
        $iconUrl = $catalogIcons[$AgentId].IconUrl
    }

    if ($null -ne $Settings -and $Settings.Contains('agents') -and $Settings.agents.Contains($AgentId)) {
        $agentCfg = $Settings.agents[$AgentId]
        if ($agentCfg.Contains('badge') -and -not [string]::IsNullOrWhiteSpace([string]$agentCfg.badge)) {
            $badge = [string]$agentCfg.badge
        }
        if ($agentCfg.Contains('iconUrl') -and -not [string]::IsNullOrWhiteSpace([string]$agentCfg.iconUrl)) {
            $iconUrl = [string]$agentCfg.iconUrl
        }
    }

    return [ordered]@{
        Badge   = $badge
        IconUrl = $iconUrl
    }
}

function Format-WatchTitle {
    param(
        [string]$AgentId,
        [string]$ProjectName,
        [string]$StatusShort,
        [AllowNull()][System.Collections.IDictionary]$Settings = $null
    )

    $profile = Get-AgentDisplayProfile -AgentId $AgentId -Settings $Settings
    $shortProject = Limit-Text -Text $ProjectName -MaximumLength 14 -Fallback 'AI任务'
    $shortStatus = if ([string]::IsNullOrWhiteSpace($StatusShort)) { '状态更新' } else { $StatusShort.Trim() }

    # Bark 通道已携带智能体官方 Logo 头像（icon URL），标题不再重复显示 🟠/🟢/🚀 等符号
    $isBarkWithIcon = ($null -ne $Settings -and [string]$Settings.activeProvider -eq 'bark' -and -not [string]::IsNullOrWhiteSpace([string]$profile.IconUrl))
    if ($isBarkWithIcon) {
        return ('{0} · {1}' -f $shortProject, $shortStatus)
    }

    return ('{0} {1} · {2}' -f $profile.Badge, $shortProject, $shortStatus)
}

function Resolve-ProjectName {
    param(
        [AllowNull()][string]$Cwd,
        [string]$FallbackName = 'AI任务',
        [AllowNull()][System.Collections.IDictionary]$Settings,
        [AllowNull()][string[]]$KnownSecrets
    )

    $projectName = $FallbackName
    $normalizedCwd = ''
    if (-not [string]::IsNullOrWhiteSpace($Cwd)) {
        $normalizedCwd = $Cwd.TrimEnd('\', '/')
        $leaf = Split-Path -Leaf $normalizedCwd
        if (-not [string]::IsNullOrWhiteSpace($leaf)) {
            $projectName = $leaf
        }
        else {
            $projectName = $normalizedCwd
        }
    }

    if ($null -ne $Settings -and $Settings.Contains('projectAliases') -and ($Settings.projectAliases -is [System.Collections.IDictionary])) {
        foreach ($key in $Settings.projectAliases.Keys) {
            if ($key -eq $normalizedCwd -or $key -eq $projectName) {
                $alias = [string]$Settings.projectAliases[$key]
                if (-not [string]::IsNullOrWhiteSpace($alias)) {
                    $projectName = $alias
                    break
                }
            }
        }
    }

    $maxLen = 24
    if ($null -ne $Settings -and $Settings.Contains('watch') -and $Settings.watch.Contains('projectNameMaxLen')) {
        $maxLen = [int]$Settings.watch.projectNameMaxLen
    }
    return Limit-Text -Text (Protect-Text -Value $projectName -KnownSecrets $KnownSecrets) -MaximumLength $maxLen -Fallback $FallbackName
}

function Get-Sha256 {
    param([string]$Value)

    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Value)
        return ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

function Resolve-AgentPaths {
    param(
        [string]$AgentId,
        [System.Collections.IDictionary]$Settings
    )

    $root = Get-WorkspaceRoot
    $logRel = "logs\$AgentId.log"
    $stateRel = "state\$AgentId"

    if ($Settings.Contains('agents') -and $Settings.agents.Contains($AgentId)) {
        $agentCfg = $Settings.agents[$AgentId]
        if ($agentCfg.Contains('logFile') -and -not [string]::IsNullOrWhiteSpace([string]$agentCfg.logFile)) {
            $logRel = [string]$agentCfg.logFile
        }
        if ($agentCfg.Contains('stateDir') -and -not [string]::IsNullOrWhiteSpace([string]$agentCfg.stateDir)) {
            $stateRel = [string]$agentCfg.stateDir
        }
    }

    return [ordered]@{
        LogPath  = if ([System.IO.Path]::IsPathRooted($logRel)) { $logRel } else { Join-Path $root $logRel }
        StateDir = if ([System.IO.Path]::IsPathRooted($stateRel)) { $stateRel } else { Join-Path $root $stateRel }
    }
}

function Get-StatePath {
    param(
        [string]$StateDirectory,
        [AllowNull()][string]$SessionKey
    )

    if ([string]::IsNullOrWhiteSpace($SessionKey)) { return $null }
    return Join-Path $StateDirectory ((Get-Sha256 -Value $SessionKey) + '.json')
}

function Read-TaskState {
    param([AllowNull()][string]$StatePath)

    if ([string]::IsNullOrWhiteSpace($StatePath) -or -not (Test-Path -LiteralPath $StatePath -PathType Leaf)) {
        return $null
    }
    try {
        return (Get-Content -LiteralPath $StatePath -Raw -Encoding UTF8) | ConvertFrom-Json
    }
    catch {
        return $null
    }
}

function Save-TaskState {
    param(
        [string]$StatePath,
        [AllowNull()][string]$TaskGoal,
        [AllowNull()][object]$ExistingState,
        [AllowNull()][string]$LastNotificationKey,
        [AllowNull()][string]$PromptHash = $null,
        [switch]$ResetStartTime
    )

    if ([string]::IsNullOrWhiteSpace($StatePath)) { return }
    $dir = Split-Path -Parent $StatePath
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    $startedAt = [DateTimeOffset]::Now.ToString('o')
    $existingGoal = ''
    $existingKey = ''
    $existingPromptHash = ''

    if (-not $ResetStartTime -and $null -ne $ExistingState) {
        if ($null -ne $ExistingState.PSObject.Properties['started_at'] -and -not [string]::IsNullOrWhiteSpace([string]$ExistingState.started_at)) {
            $startedAt = [string]$ExistingState.started_at
        }
        if ($null -ne $ExistingState.PSObject.Properties['task_goal'] -and -not [string]::IsNullOrWhiteSpace([string]$ExistingState.task_goal)) {
            $existingGoal = [string]$ExistingState.task_goal
        }
        elseif ($null -ne $ExistingState.PSObject.Properties['task_title'] -and -not [string]::IsNullOrWhiteSpace([string]$ExistingState.task_title)) {
            $existingGoal = [string]$ExistingState.task_title
        }
        if ($null -ne $ExistingState.PSObject.Properties['last_notification_key'] -and -not [string]::IsNullOrWhiteSpace([string]$ExistingState.last_notification_key)) {
            $existingKey = [string]$ExistingState.last_notification_key
        }
        if ($null -ne $ExistingState.PSObject.Properties['prompt_hash'] -and -not [string]::IsNullOrWhiteSpace([string]$ExistingState.prompt_hash)) {
            $existingPromptHash = [string]$ExistingState.prompt_hash
        }
    }

    $state = [ordered]@{
        started_at            = $startedAt
        task_goal             = if ([string]::IsNullOrWhiteSpace($TaskGoal)) { $existingGoal } else { $TaskGoal }
        last_notification_key = if ([string]::IsNullOrWhiteSpace($LastNotificationKey)) { $existingKey } else { $LastNotificationKey }
        prompt_hash           = if ([string]::IsNullOrWhiteSpace($PromptHash)) { $existingPromptHash } else { $PromptHash }
    }
    $state | ConvertTo-Json | Set-Content -LiteralPath $StatePath -Encoding UTF8
}

function Get-DurationInfo {
    param(
        [AllowNull()][object]$StartedAt,
        [DateTimeOffset]$FinishedAt
    )

    $result = [ordered]@{ Seconds = -1; Text = '' }
    if ($null -eq $StartedAt -or [string]::IsNullOrWhiteSpace([string]$StartedAt)) {
        return $result
    }
    try {
        $started = [DateTimeOffset]::Parse([string]$StartedAt)
        $duration = $FinishedAt - $started
        if ($duration.TotalSeconds -lt 0) { return $result }
        $result.Seconds = [math]::Floor($duration.TotalSeconds)
        if ($duration.TotalSeconds -lt 60) {
            $result.Text = ('{0}秒' -f [math]::Max(1, [math]::Floor($duration.TotalSeconds)))
        }
        elseif ($duration.TotalHours -lt 1) {
            $result.Text = ('{0}分{1}秒' -f [math]::Floor($duration.TotalMinutes), $duration.Seconds)
        }
        else {
            $result.Text = ('{0}小时{1}分' -f [math]::Floor($duration.TotalHours), $duration.Minutes)
        }
        return $result
    }
    catch {
        return $result
    }
}

function Write-NotificationLog {
    param(
        [string]$LogPath,
        [string]$EventName,
        [string]$Status,
        [AllowNull()][string]$Detail,
        [AllowNull()][string[]]$KnownSecrets
    )

    try {
        $logDirectory = Split-Path -Parent $LogPath
        if (-not (Test-Path -LiteralPath $logDirectory)) {
            New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
        }

        $safeEvent = Limit-Text -Text (Protect-Text -Value $EventName -KnownSecrets $KnownSecrets) -MaximumLength 50 -Fallback 'Unknown'
        $safeStatus = Limit-Text -Text (Protect-Text -Value $Status -KnownSecrets $KnownSecrets) -MaximumLength 30 -Fallback 'unknown'
        $safeDetail = Limit-Text -Text (Protect-Text -Value $Detail -KnownSecrets $KnownSecrets) -MaximumLength 500 -Fallback '无详细信息'
        $line = '{0} | event={1} | status={2} | detail={3}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $safeEvent, $safeStatus, $safeDetail
        Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
    }
    catch {
        # 日志失败不能阻断智能体
    }
}

function Test-IsQuietHours {
    param(
        [System.Collections.IDictionary]$Settings,
        [DateTimeOffset]$Now = [DateTimeOffset]::Now
    )

    try {
        $qh = $Settings.filters.quietHours
        if (-not [bool]$qh.enabled) { return $false }
        $startTs = [TimeSpan]::Parse([string]$qh.start)
        $endTs = [TimeSpan]::Parse([string]$qh.end)
        $current = $Now.TimeOfDay

        if ($startTs -le $endTs) {
            return ($current -ge $startTs -and $current -lt $endTs)
        }
        # 跨午夜时段（如 23:00 - 08:00）
        return ($current -ge $startTs -or $current -lt $endTs)
    }
    catch {
        return $false
    }
}

function Invoke-MaintenanceCleanup {
    param(
        [System.Collections.IDictionary]$Settings,
        [switch]$Force
    )

    try {
        $root = Get-WorkspaceRoot
        $markerPath = Join-Path $root 'state\.last-cleanup'
        $today = Get-Date -Format 'yyyy-MM-dd'
        if (-not $Force -and (Test-Path -LiteralPath $markerPath -PathType Leaf)) {
            $lastRun = (Get-Content -LiteralPath $markerPath -Raw -Encoding UTF8).Trim()
            if ($lastRun -eq $today) { return [ordered]@{ Skipped = $true; RemovedStates = 0; TrimmedLogs = 0 } }
        }

        $stateDays = [int]$Settings.maintenance.stateRetentionDays
        $logDays = [int]$Settings.maintenance.logRetentionDays
        $stateCutoff = (Get-Date).AddDays(-[math]::Max(1, $stateDays))
        $logCutoff = (Get-Date).AddDays(-[math]::Max(1, $logDays))
        $removedStates = 0
        $trimmedLogs = 0

        foreach ($agentId in $Settings.agents.Keys) {
            $paths = Resolve-AgentPaths -AgentId $agentId -Settings $Settings
            if (Test-Path -LiteralPath $paths.StateDir -PathType Container) {
                $expired = Get-ChildItem -LiteralPath $paths.StateDir -Filter '*.json' -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.LastWriteTime -lt $stateCutoff }
                foreach ($file in $expired) {
                    Remove-Item -LiteralPath $file.FullName -Force -ErrorAction SilentlyContinue
                    $removedStates++
                }
            }

            if (Test-Path -LiteralPath $paths.LogPath -PathType Leaf) {
                $lines = Get-Content -LiteralPath $paths.LogPath -Encoding UTF8 -ErrorAction SilentlyContinue
                if ($null -ne $lines -and $lines.Count -gt 0) {
                    $kept = New-Object System.Collections.Generic.List[string]
                    $removedAny = $false
                    foreach ($line in $lines) {
                        if ($line -match '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\s*\|') {
                            try {
                                $dt = [DateTime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', $null)
                                if ($dt -lt $logCutoff) {
                                    $removedAny = $true
                                    continue
                                }
                            }
                            catch {}
                        }
                        $kept.Add($line)
                    }
                    if ($removedAny) {
                        Set-Content -LiteralPath $paths.LogPath -Value $kept -Encoding UTF8
                        $trimmedLogs++
                    }
                }
            }
        }

        $markerDir = Split-Path -Parent $markerPath
        if (-not (Test-Path -LiteralPath $markerDir)) {
            New-Item -ItemType Directory -Path $markerDir -Force | Out-Null
        }
        Set-Content -LiteralPath $markerPath -Value $today -Encoding UTF8
        return [ordered]@{ Skipped = $false; RemovedStates = $removedStates; TrimmedLogs = $trimmedLogs }
    }
    catch {
        return [ordered]@{ Skipped = $true; RemovedStates = 0; TrimmedLogs = 0 }
    }
}

function Invoke-WatchNotification {
    param(
        [Parameter(Mandatory = $true)][string]$AgentId,
        [Parameter(Mandatory = $true)][string]$EventName,
        [Parameter(Mandatory = $true)][string]$Title,
        [Parameter(Mandatory = $true)][string[]]$MessageLines,
        [AllowNull()][string]$SessionKey = '',
        [AllowNull()][string]$TurnKey = '',
        [AllowNull()][string]$ToolName = '',
        [int]$DurationSeconds = -1,
        [bool]$Urgent = $false,
        [bool]$DryRun = $false,
        [AllowNull()][System.Collections.IDictionary]$Settings = $null
    )

    if ($null -eq $Settings) { $Settings = Get-WatchSettings }
    $paths = Resolve-AgentPaths -AgentId $AgentId -Settings $Settings
    $secrets = Get-WatchSecrets
    $knownSecrets = Get-KnownSecretValues -Secrets $secrets

    # 1. 智能体开关检查
    if ($Settings.agents.Contains($AgentId) -and (-not [bool]$Settings.agents[$AgentId].enabled)) {
        Write-NotificationLog -LogPath $paths.LogPath -EventName $EventName -Status 'skipped' -Detail "智能体 [$AgentId] 已在控制台停用" -KnownSecrets $knownSecrets
        return [ordered]@{ Sent = $false; Status = 'skipped'; Reason = 'agent_disabled' }
    }

    # 2. 安静时段过滤（仅抑制非紧急完成通知）
    if (-not $Urgent -and (Test-IsQuietHours -Settings $Settings)) {
        Write-NotificationLog -LogPath $paths.LogPath -EventName $EventName -Status 'skipped' -Detail '安静时段内跳过普通完成通知' -KnownSecrets $knownSecrets
        return [ordered]@{ Sent = $false; Status = 'skipped'; Reason = 'quiet_hours' }
    }

    # 3. 最短耗时阈值过滤（仅抑制非紧急完成通知）
    $minSec = [int]$Settings.filters.minDurationSeconds
    if (-not $Urgent -and $minSec -gt 0 -and $DurationSeconds -ge 0 -and $DurationSeconds -lt $minSec) {
        Write-NotificationLog -LogPath $paths.LogPath -EventName $EventName -Status 'skipped' -Detail ("耗时 {0}秒 低于阈值 {1}秒，跳过通知" -f $DurationSeconds, $minSec) -KnownSecrets $knownSecrets
        return [ordered]@{ Sent = $false; Status = 'skipped'; Reason = 'below_min_duration' }
    }

    # 4. 构造脱敏后的标题与多行正文
    $maxMsgLen = [int]$Settings.watch.maxMessageLength
    $safeTitle = Limit-Text -Text (Protect-Text -Value $Title -KnownSecrets $knownSecrets) -MaximumLength 100 -Fallback 'AI任务通知'
    $safeMessage = Limit-Text -Text (Protect-MultilineText -Value ($MessageLines -join "`n") -KnownSecrets $knownSecrets) -MaximumLength $maxMsgLen -Fallback '无可用通知内容'

    # 5. 会话级去重
    $statePath = Get-StatePath -StateDirectory $paths.StateDir -SessionKey $SessionKey
    $state = Read-TaskState -StatePath $statePath
    $dedupSeed = if (-not [string]::IsNullOrWhiteSpace($TurnKey)) {
        "{0}|{1}|{2}|{3}|{4}" -f $AgentId, $EventName, $SessionKey, $TurnKey, $ToolName
    }
    else {
        "{0}|{1}|{2}|{3}|{4}" -f $AgentId, $EventName, $SessionKey, $ToolName, $safeMessage
    }
    $notificationKey = Get-Sha256 -Value $dedupSeed

    if ([bool]$Settings.filters.dedupEnabled -and $null -ne $state -and $null -ne $state.PSObject.Properties['last_notification_key'] -and ([string]$state.last_notification_key -eq $notificationKey)) {
        Write-NotificationLog -LogPath $paths.LogPath -EventName $EventName -Status 'skipped' -Detail '重复事件已忽略' -KnownSecrets $knownSecrets
        return [ordered]@{ Sent = $false; Status = 'skipped'; Reason = 'duplicate' }
    }

    # 6. 离线 Dry-Run
    if ($DryRun) {
        if (-not [string]::IsNullOrWhiteSpace($statePath)) {
            Save-TaskState -StatePath $statePath -TaskGoal $null -ExistingState $state -LastNotificationKey $notificationKey
        }
        $detail = 'provider={0}; urgent={1}; title={2}; message={3}' -f $Settings.activeProvider, $Urgent, $safeTitle, ($safeMessage -replace "`r?`n", ' | ')
        Write-NotificationLog -LogPath $paths.LogPath -EventName $EventName -Status 'dry-run' -Detail $detail -KnownSecrets $knownSecrets
        return [ordered]@{ Sent = $false; Status = 'dry-run'; Title = $safeTitle; Message = $safeMessage }
    }

    # 7. 调用推送通道模块发送（使用 -Global 避免覆盖调用方脚本作用域）
    if (-not (Get-Command Send-ProviderNotification -ErrorAction SilentlyContinue)) {
        Import-Module (Join-Path $PSScriptRoot 'Providers.psm1') -Global
    }
    $sendResult = Send-ProviderNotification `
        -Title $safeTitle `
        -Message $safeMessage `
        -AgentId $AgentId `
        -Urgent $Urgent `
        -Settings $Settings `
        -Secrets $secrets `
        -KnownSecrets $knownSecrets

    if ($sendResult.Success) {
        if (-not [string]::IsNullOrWhiteSpace($statePath)) {
            Save-TaskState -StatePath $statePath -TaskGoal $null -ExistingState $state -LastNotificationKey $notificationKey
        }
        Write-NotificationLog -LogPath $paths.LogPath -EventName $EventName -Status 'success' -Detail ("[{0}] {1}" -f $sendResult.Provider, $sendResult.Detail) -KnownSecrets $knownSecrets
        return [ordered]@{ Sent = $true; Status = 'success'; Provider = $sendResult.Provider; Detail = $sendResult.Detail }
    }
    else {
        $statusWord = if ($sendResult.Skipped) { 'skipped' } else { 'failed' }
        Write-NotificationLog -LogPath $paths.LogPath -EventName $EventName -Status $statusWord -Detail ("[{0}] {1}" -f $sendResult.Provider, $sendResult.Detail) -KnownSecrets $knownSecrets
        return [ordered]@{ Sent = $false; Status = $statusWord; Provider = $sendResult.Provider; Detail = $sendResult.Detail }
    }
}

Export-ModuleMember -Function *
