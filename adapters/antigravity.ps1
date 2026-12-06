# Antigravity 通知适配器（兼容 Windows PowerShell 5.1）
# 契约要求：所有分支必须向 stdout 输出合法 JSON，且不能输出多余文本。
$ErrorActionPreference = 'Stop'
[Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false)
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$AgentId = 'antigravity'
$RootDir = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $RootDir 'core\NotifyCore.psm1') -Force

$eventName = 'Unknown'
$stdoutJson = '{}'
$settings = Get-WatchSettings
$paths = Resolve-AgentPaths -AgentId $AgentId -Settings $settings

try {
    $rawInput = [Console]::In.ReadToEnd()
    if ([string]::IsNullOrWhiteSpace($rawInput)) {
        Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'skipped' -Detail 'stdin 为空' -KnownSecrets $null
        [Console]::Out.Write($stdoutJson)
        exit 0
    }

    try {
        $hook = $rawInput | ConvertFrom-Json
    }
    catch {
        Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'skipped' -Detail 'stdin 不是有效 JSON' -KnownSecrets $null
        [Console]::Out.Write($stdoutJson)
        exit 0
    }

    $detectedEvent = Get-FirstValue -InputObject $hook -Names @('hookEventName', 'hook_event_name', 'eventName')
    if ($null -ne $detectedEvent) { $eventName = [string]$detectedEvent }

    if ($eventName -eq 'PreToolUse') {
        $stdoutJson = '{"decision":"allow"}'
    }
    elseif ($eventName -eq 'Stop') {
        $stdoutJson = '{"decision":"allow"}'
    }

    $sessionKey = [string](Get-FirstValue -InputObject $hook -Names @('conversationId', 'session_id', 'sessionId'))
    $statePath = Get-StatePath -StateDirectory $paths.StateDir -SessionKey $sessionKey
    $lastUserInput = Get-FirstValue -InputObject $hook -Names @('lastUserInput', 'prompt', 'userPrompt')

    # PreInvocation：每轮首调（invocationNum <= 1 或用户输入变化）记录开始时间和目标，不发通知
    if ($eventName -eq 'PreInvocation') {
        $invNum = 1
        $rawInv = Get-FirstValue -InputObject $hook -Names @('invocationNum')
        if ($null -ne $rawInv -and ([string]$rawInv -match '^\d+$')) {
            $invNum = [int]$rawInv
        }

        $existingState = Read-TaskState -StatePath $statePath
        $promptText = [string]$lastUserInput
        $promptHash = if (-not [string]::IsNullOrWhiteSpace($promptText)) { Get-Sha256 -Value $promptText } else { '' }
        $prevHash = if ($null -ne $existingState -and $null -ne $existingState.PSObject.Properties['prompt_hash']) { [string]$existingState.prompt_hash } else { '' }
        $isNewTurn = ($invNum -le 1) -or ($null -eq $existingState) -or (-not [string]::IsNullOrWhiteSpace($promptHash) -and $promptHash -ne $prevHash)

        if ($isNewTurn -and -not [string]::IsNullOrWhiteSpace($statePath)) {
            $taskGoal = Get-TaskGoal -Prompt $lastUserInput -KnownSecrets $null -MaxLength ([int]$settings.watch.maxGoalStorageLen)
            Save-TaskState -StatePath $statePath -TaskGoal $taskGoal -ExistingState $null -LastNotificationKey $null -PromptHash $promptHash -ResetStartTime
            Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'recorded' -Detail '已记录 Antigravity 本轮开始时间和目标' -KnownSecrets $null
            $null = Invoke-MaintenanceCleanup -Settings $settings
        }
        [Console]::Out.Write($stdoutJson)
        exit 0
    }

    $secrets = Get-WatchSecrets
    $knownSecrets = Get-KnownSecretValues -Secrets $secrets

    $cwd = [string](Get-FirstValue -InputObject $hook -Names @('cwd', 'workingDirectory'))
    if ([string]::IsNullOrWhiteSpace($cwd) -and $null -ne $hook.PSObject.Properties['workspacePaths'] -and $hook.workspacePaths.Count -gt 0) {
        $cwd = [string]$hook.workspacePaths[0]
    }
    $projectName = Resolve-ProjectName -Cwd $cwd -FallbackName 'Antigravity' -Settings $settings -KnownSecrets $knownSecrets

    $taskState = Read-TaskState -StatePath $statePath
    $taskGoal = '未识别任务目标'
    if ($null -ne $taskState -and $null -ne $taskState.PSObject.Properties['task_goal'] -and -not [string]::IsNullOrWhiteSpace([string]$taskState.task_goal)) {
        $taskGoal = Limit-Text -Text (Protect-Text -Value $taskState.task_goal -KnownSecrets $knownSecrets) -MaximumLength ([int]$settings.watch.maxGoalStorageLen) -Fallback '未识别任务目标'
    }
    elseif (-not [string]::IsNullOrWhiteSpace([string]$lastUserInput)) {
        $taskGoal = Get-TaskGoal -Prompt $lastUserInput -KnownSecrets $knownSecrets -MaxLength ([int]$settings.watch.maxGoalStorageLen)
    }

    $now = [DateTimeOffset]::Now
    $timeText = $now.ToString('HH:mm')
    $durationInfo = if ($null -ne $taskState -and $null -ne $taskState.PSObject.Properties['started_at']) {
        Get-DurationInfo -StartedAt $taskState.started_at -FinishedAt $now
    }
    else {
        [ordered]@{ Seconds = -1; Text = '' }
    }

    $watchTaskGoal = Get-WatchTaskGoal -TaskGoal $taskGoal -MaximumWatchGoalLength ([int]$settings.watch.maxWatchGoalLength)
    $title = "Antigravity · $projectName"
    $messageLines = @()
    $urgent = $false
    $toolName = ''
    $turnKey = [string](Get-FirstValue -InputObject $hook -Names @('stepIdx', 'executionNum'))

    switch ($eventName) {
        'PreToolUse' {
            $toolName = [string](Get-NestedValue -InputObject $hook -Paths @(@('toolCall', 'name'), @('tool_call', 'name')))
            if ([string]::IsNullOrWhiteSpace($toolName)) {
                $toolName = [string](Get-FirstValue -InputObject $hook -Names @('toolName', 'tool_name'))
            }
            if ($toolName -notin @('ask_question')) {
                [Console]::Out.Write($stdoutJson)
                exit 0
            }

            $urgent = $true
            $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '👤需选择' -Settings $settings
            $messageLines += '状态：需要你选择'
            $messageLines += "目标：$watchTaskGoal"
            $messageLines += "时间：$timeText"
            $messageLines += '操作：返回 Antigravity 回答问题'
        }
        'Stop' {
            $termReason = [string](Get-FirstValue -InputObject $hook -Names @('terminationReason'))
            $errText = [string](Get-FirstValue -InputObject $hook -Names @('error'))

            if ($termReason -eq 'USER_CANCELED') {
                Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'skipped' -Detail '用户主动取消，跳过通知' -KnownSecrets $knownSecrets
                [Console]::Out.Write($stdoutJson)
                exit 0
            }

            if ($termReason -eq 'ERROR' -or -not [string]::IsNullOrWhiteSpace($errText)) {
                $urgent = $true
                $safeErr = Limit-Text -Text (Protect-Text -Value $errText -KnownSecrets $knownSecrets) -MaximumLength 100 -Fallback '执行异常终止'
                $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '❌已失败' -Settings $settings
                $messageLines += '状态：任务执行失败'
                $messageLines += "目标：$watchTaskGoal"
                if (-not [string]::IsNullOrWhiteSpace($durationInfo.Text)) {
                    $messageLines += "时间：$timeText｜耗时：$($durationInfo.Text)"
                }
                else {
                    $messageLines += "时间：$timeText"
                }
                $messageLines += "原因：$safeErr"
                $messageLines += '操作：返回 Antigravity 查看详情'
            }
            else {
                $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '✅已完成' -Settings $settings
                $messageLines += '状态：任务已完成'
                $messageLines += "目标：$watchTaskGoal"
                if (-not [string]::IsNullOrWhiteSpace($durationInfo.Text)) {
                    $messageLines += "完成：$timeText｜耗时：$($durationInfo.Text)"
                }
                else {
                    $messageLines += "完成：$timeText"
                }
                $messageLines += '来源：Antigravity'
            }
        }
        default {
            [Console]::Out.Write($stdoutJson)
            exit 0
        }
    }

    $dryRun = ($env:AGY_WATCH_DRY_RUN -eq '1') -or ($env:AI_WATCH_DRY_RUN -eq '1')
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

[Console]::Out.Write($stdoutJson)
exit 0
