# Codex Desktop 通知适配器（兼容 Windows PowerShell 5.1）
$ErrorActionPreference = 'Stop'
[Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false)
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$AgentId = 'codex-desktop'
$RootDir = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $RootDir 'core\NotifyCore.psm1') -Force

$eventName = 'Unknown'
$settings = Get-WatchSettings
$paths = Resolve-AgentPaths -AgentId $AgentId -Settings $settings

try {
    $rawInput = [Console]::In.ReadToEnd()
    if ([string]::IsNullOrWhiteSpace($rawInput)) {
        Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'skipped' -Detail 'stdin 为空' -KnownSecrets $null
        exit 0
    }

    try {
        $hook = $rawInput | ConvertFrom-Json
    }
    catch {
        Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'skipped' -Detail 'stdin 不是有效 JSON' -KnownSecrets $null
        exit 0
    }

    $detectedEvent = Get-FirstValue -InputObject $hook -Names @('hook_event_name', 'hookEventName', 'event_name', 'eventName')
    if ($null -ne $detectedEvent) { $eventName = [string]$detectedEvent }

    $sessionKey = [string](Get-FirstValue -InputObject $hook -Names @('session_id', 'sessionId', 'thread_id', 'threadId', 'conversation_id', 'conversationId'))
    $turnKey = [string](Get-FirstValue -InputObject $hook -Names @('turn_id', 'turnId', 'request_id', 'requestId', 'tool_use_id', 'toolUseId'))
    $statePath = Get-StatePath -StateDirectory $paths.StateDir -SessionKey $sessionKey

    if ($eventName -eq 'UserPromptSubmit') {
        $prompt = Get-FirstValue -InputObject $hook -Names @('prompt', 'user_prompt', 'userPrompt', 'message')
        $taskGoal = Get-TaskGoal -Prompt $prompt -KnownSecrets $null -MaxLength ([int]$settings.watch.maxGoalStorageLen)
        if (-not [string]::IsNullOrWhiteSpace($statePath)) {
            Save-TaskState -StatePath $statePath -TaskGoal $taskGoal -ExistingState $null -LastNotificationKey $null -ResetStartTime
            Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'recorded' -Detail '已记录本轮开始时间和脱敏目标' -KnownSecrets $null
        }
        else {
            Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'skipped' -Detail '未提供会话标识，无法记录任务状态' -KnownSecrets $null
        }
        $null = Invoke-MaintenanceCleanup -Settings $settings
        exit 0
    }

    $toolName = [string](Get-FirstValue -InputObject $hook -Names @('tool_name', 'toolName'))
    if ([string]::IsNullOrWhiteSpace($toolName)) {
        $toolName = [string](Get-NestedValue -InputObject $hook -Paths @(@('tool', 'name'), @('tool_call', 'name'), @('toolCall', 'name')))
    }

    if ($eventName -eq 'PreToolUse' -and $toolName -notin @('request_user_input', 'RequestUserInput')) {
        $safeTool = Limit-Text -Text (Protect-Text -Value $toolName -KnownSecrets $null) -MaximumLength 60 -Fallback '未识别工具'
        Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'skipped' -Detail ("普通工具调用不通知；tool={0}" -f $safeTool) -KnownSecrets $null
        exit 0
    }

    $secrets = Get-WatchSecrets
    $knownSecrets = Get-KnownSecretValues -Secrets $secrets

    $cwd = [string](Get-FirstValue -InputObject $hook -Names @('cwd', 'working_directory', 'workingDirectory', 'project_dir'))
    $projectName = Resolve-ProjectName -Cwd $cwd -FallbackName 'Codex任务' -Settings $settings -KnownSecrets $knownSecrets

    $state = Read-TaskState -StatePath $statePath
    $taskGoal = '未识别任务目标'
    if ($null -ne $state -and $null -ne $state.PSObject.Properties['task_goal'] -and -not [string]::IsNullOrWhiteSpace([string]$state.task_goal)) {
        $taskGoal = Limit-Text -Text (Protect-Text -Value $state.task_goal -KnownSecrets $knownSecrets) -MaximumLength ([int]$settings.watch.maxGoalStorageLen) -Fallback '未识别任务目标'
    }

    $now = [DateTimeOffset]::Now
    $timeText = $now.ToString('HH:mm')
    $durationInfo = if ($null -ne $state -and $null -ne $state.PSObject.Properties['started_at']) {
        Get-DurationInfo -StartedAt $state.started_at -FinishedAt $now
    }
    else {
        [ordered]@{ Seconds = -1; Text = '' }
    }

    $watchTaskGoal = Get-WatchTaskGoal -TaskGoal $taskGoal -MaximumWatchGoalLength ([int]$settings.watch.maxWatchGoalLength)
    $title = "Codex通知 · $projectName"
    $messageLines = @()
    $urgent = $false

    switch ($eventName) {
        'PreToolUse' {
            $urgent = $true
            $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '👤需选择' -Settings $settings
            $messageLines += '状态：需要你选择或输入'
            $messageLines += "目标：$watchTaskGoal"
            $messageLines += "时间：$timeText"
            $messageLines += '操作：返回 Codex Desktop 处理'
        }
        'PermissionRequest' {
            $urgent = $true
            $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '🔐需授权' -Settings $settings
            $messageLines += '状态：需要授权'
            $messageLines += "目标：$watchTaskGoal"
            $messageLines += "时间：$timeText"
            $messageLines += '操作：返回 Codex Desktop 确认'
        }
        'Stop' {
            $status = [string](Get-FirstValue -InputObject $hook -Names @('status', 'stop_status', 'stopStatus', 'outcome'))
            if ($status -match '(?i)^(success|succeeded|completed|complete)$') {
                $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '✅已完成' -Settings $settings
                $messageLines += '状态：任务已完成'
            }
            elseif ($status -match '(?i)^(failed|failure|error|cancelled|canceled|interrupted)$') {
                $urgent = $true
                $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '⚠️需查看' -Settings $settings
                $messageLines += '状态：本轮结束，需要查看结果'
            }
            else {
                $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '📬已结束' -Settings $settings
                $messageLines += '状态：Codex 本轮已结束'
            }
            $messageLines += "目标：$watchTaskGoal"
            if ([string]::IsNullOrWhiteSpace($durationInfo.Text)) {
                $messageLines += "时间：$timeText"
            }
            else {
                $messageLines += "时间：$timeText｜耗时：$($durationInfo.Text)"
            }
            $messageLines += '操作：请查看 Codex Desktop 结果'
        }
        default {
            Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'skipped' -Detail '未配置的 Hook 事件' -KnownSecrets $knownSecrets
            exit 0
        }
    }

    $dryRun = ($env:CODEX_PUSHOVER_DRY_RUN -eq '1') -or ($env:AI_WATCH_DRY_RUN -eq '1')
    $null = Invoke-WatchNotification `
        -AgentId $AgentId `
        -EventName $eventName `
        -Title $title `
        -MessageLines $messageLines `
        -SessionKey $sessionKey `
        -TurnKey $turnKey `
        -ToolName $toolName `
        -DurationSeconds ([int]$durationInfo.Seconds) `
        -Urgent $urgent `
        -DryRun $dryRun `
        -Settings $settings
}
catch {
    $safeError = Protect-Text -Value $_.Exception.Message -KnownSecrets $null
    Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'failed' -Detail $safeError -KnownSecrets $null
}

exit 0
