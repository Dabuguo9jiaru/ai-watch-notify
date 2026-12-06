# Claude Code 通知适配器（兼容 Windows PowerShell 5.1）
$ErrorActionPreference = 'Stop'
[Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false)
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$AgentId = 'claude-code'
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

    $detectedEvent = Get-FirstValue -InputObject $hook -Names @('hook_event_name', 'hookEventName', 'event_name')
    if ($null -ne $detectedEvent) { $eventName = [string]$detectedEvent }

    $sessionKey = [string](Get-FirstValue -InputObject $hook -Names @('session_id', 'sessionId'))
    $turnKey = [string](Get-FirstValue -InputObject $hook -Names @('turn_id', 'turnId', 'tool_use_id', 'toolUseId'))
    $statePath = Get-StatePath -StateDirectory $paths.StateDir -SessionKey $sessionKey

    if ($eventName -eq 'UserPromptSubmit') {
        $prompt = Get-FirstValue -InputObject $hook -Names @('prompt', 'user_prompt', 'userPrompt', 'message')
        $taskGoal = Get-TaskGoal -Prompt $prompt -KnownSecrets $null -MaxLength ([int]$settings.watch.maxGoalStorageLen)
        if (-not [string]::IsNullOrWhiteSpace($statePath)) {
            Save-TaskState -StatePath $statePath -TaskGoal $taskGoal -ExistingState $null -LastNotificationKey $null -ResetStartTime
            Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'recorded' -Detail '已记录本轮任务开始时间和任务目标' -KnownSecrets $null
        }
        else {
            Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'skipped' -Detail '未提供 session_id，无法记录任务状态' -KnownSecrets $null
        }
        $null = Invoke-MaintenanceCleanup -Settings $settings
        exit 0
    }

    $secrets = Get-WatchSecrets
    $knownSecrets = Get-KnownSecretValues -Secrets $secrets

    $cwd = [string](Get-FirstValue -InputObject $hook -Names @('cwd', 'working_directory', 'project_dir'))
    $projectName = Resolve-ProjectName -Cwd $cwd -FallbackName 'Claude任务' -Settings $settings -KnownSecrets $knownSecrets

    $taskState = Read-TaskState -StatePath $statePath
    $taskGoal = '未识别任务目标'
    if ($null -ne $taskState) {
        if ($null -ne $taskState.PSObject.Properties['task_goal'] -and -not [string]::IsNullOrWhiteSpace([string]$taskState.task_goal)) {
            $taskGoal = Limit-Text -Text (Protect-Text -Value $taskState.task_goal -KnownSecrets $knownSecrets) -MaximumLength ([int]$settings.watch.maxGoalStorageLen) -Fallback '未识别任务目标'
        }
        elseif ($null -ne $taskState.PSObject.Properties['task_title'] -and -not [string]::IsNullOrWhiteSpace([string]$taskState.task_title)) {
            $taskGoal = Limit-Text -Text (Protect-Text -Value $taskState.task_title -KnownSecrets $knownSecrets) -MaximumLength ([int]$settings.watch.maxGoalStorageLen) -Fallback '未识别任务目标'
        }
    }

    $finishedAt = [DateTimeOffset]::Now
    $finishedTime = $finishedAt.ToString('HH:mm')
    $durationInfo = if ($null -ne $taskState -and $null -ne $taskState.PSObject.Properties['started_at']) {
        Get-DurationInfo -StartedAt $taskState.started_at -FinishedAt $finishedAt
    }
    else {
        [ordered]@{ Seconds = -1; Text = '' }
    }

    $watchTaskGoal = Get-WatchTaskGoal -TaskGoal $taskGoal -MaximumWatchGoalLength ([int]$settings.watch.maxWatchGoalLength)
    $title = "Claude通知 · $projectName"
    $messageLines = @()
    $urgent = $false
    $toolName = ''

    switch -Regex ($eventName) {
        '^PreToolUse$' {
            $toolName = [string](Get-FirstValue -InputObject $hook -Names @('tool_name', 'toolName'))
            if ($toolName -notin @('AskUserQuestion', 'ExitPlanMode')) {
                Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'skipped' -Detail '不是需要用户决策的工具调用' -KnownSecrets $knownSecrets
                exit 0
            }

            $urgent = $true
            if ($toolName -eq 'ExitPlanMode') {
                $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '📋待审批' -Settings $settings
                $messageLines += '状态：计划已完成，需要你审批'
                $messageLines += "目标：$watchTaskGoal"
                $messageLines += "时间：$finishedTime"
                $messageLines += '操作：返回 Claude Code 审批计划'
            }
            else {
                $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '👤需选择' -Settings $settings
                $messageLines += '状态：需要你选择'
                $messageLines += "目标：$watchTaskGoal"
                $messageLines += "时间：$finishedTime"
                $messageLines += '操作：返回 Claude Code 选择'
            }
            break
        }
        '^Stop$' {
            $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '✅已完成' -Settings $settings
            $messageLines += '状态：任务已完成'
            $messageLines += "目标：$watchTaskGoal"
            if (-not [string]::IsNullOrWhiteSpace($durationInfo.Text)) {
                $messageLines += "完成：$finishedTime｜耗时：$($durationInfo.Text)"
            }
            else {
                $messageLines += "完成：$finishedTime"
            }

            $assistantMessage = Get-FirstValue -InputObject $hook -Names @('last_assistant_message', 'lastAssistantMessage', 'message', 'result', 'summary')
            $followUpAction = Get-FollowUpAction -AssistantMessage $assistantMessage -KnownSecrets $knownSecrets
            if (-not [string]::IsNullOrWhiteSpace($followUpAction)) {
                $messageLines += "后续：$followUpAction"
            }
            break
        }
        '^StopFailure$' {
            $urgent = $true
            $errorMessage = Get-FirstValue -InputObject $hook -Names @('error', 'error_message', 'errorMessage', 'message', 'reason', 'details')
            $safeError = Limit-Text -Text (Protect-Text -Value $errorMessage -KnownSecrets $knownSecrets) -MaximumLength 120 -Fallback '未提供错误原因'

            if ($safeError -match '(?i)(timed?\s*out|timeout|超时|ETIMEDOUT|ESOCKETTIMEDOUT|408|504)') {
                $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '⏱接口超时' -Settings $settings
                $statusText = 'API接口超时'
                $followUpAction = '请检查接口状态后重试'
            }
            elseif ($safeError -match '(?i)(network|connection|connect|socket|DNS|ENOTFOUND|ECONNREFUSED|ECONNRESET|网络|连接)') {
                $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '📡网络失败' -Settings $settings
                $statusText = '网络连接失败'
                $followUpAction = '请检查网络连接后重试'
            }
            else {
                $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '❌已失败' -Settings $settings
                $statusText = '任务执行失败'
                $followUpAction = '请返回 Claude Code 查看详情'
            }

            $messageLines += "状态：$statusText"
            $messageLines += "目标：$watchTaskGoal"
            if (-not [string]::IsNullOrWhiteSpace($durationInfo.Text)) {
                $messageLines += "时间：$finishedTime｜耗时：$($durationInfo.Text)"
            }
            else {
                $messageLines += "时间：$finishedTime"
            }
            $messageLines += "原因：$safeError"
            $messageLines += "后续：$followUpAction"
            break
        }
        '^Notification$' {
            $notificationType = [string](Get-FirstValue -InputObject $hook -Names @('notification_type', 'notificationType', 'type'))
            $urgent = $true

            switch ($notificationType) {
                'permission_prompt' {
                    $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '🔐需授权' -Settings $settings
                    $messageLines += '状态：需要授权'
                    $messageLines += "目标：$watchTaskGoal"
                    $messageLines += "时间：$finishedTime"
                    $messageLines += '操作：返回 Claude Code 确认'
                }
                'agent_needs_input' {
                    $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '👤需输入' -Settings $settings
                    $messageLines += '状态：需要你输入'
                    $messageLines += "目标：$watchTaskGoal"
                    $messageLines += "时间：$finishedTime"
                    $messageLines += '操作：返回 Claude Code 输入'
                }
                'elicitation_dialog' {
                    $title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort '👤需确认' -Settings $settings
                    $messageLines += '状态：需要你确认或选择'
                    $messageLines += "目标：$watchTaskGoal"
                    $messageLines += "时间：$finishedTime"
                    $messageLines += '操作：返回 Claude Code 处理'
                }
                default {
                    Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'skipped' -Detail ("未配置的 Notification 类型：{0}" -f (Protect-Text -Value $notificationType -KnownSecrets $knownSecrets)) -KnownSecrets $knownSecrets
                    exit 0
                }
            }
            break
        }
        default {
            Write-NotificationLog -LogPath $paths.LogPath -EventName $eventName -Status 'skipped' -Detail '未配置的 Hook 事件' -KnownSecrets $knownSecrets
            exit 0
        }
    }

    $dryRun = ($env:CLAUDE_PUSHOVER_DRY_RUN -eq '1') -or ($env:AI_WATCH_DRY_RUN -eq '1')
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
