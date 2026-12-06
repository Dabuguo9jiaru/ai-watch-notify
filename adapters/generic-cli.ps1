# 通用智能体 / 自定义脚本通知适配器（支持命令行参数直发手表通知）
param(
    [string]$AgentId = 'custom',
    [ValidateSet('completed', 'failed', 'permission', 'choice', 'input', 'info')]
    [string]$Status = 'completed',
    [string]$Project = '',
    [string]$Goal = '任务状态更新',
    [string]$Action = '',
    [string]$SessionKey = '',
    [int]$DurationSeconds = -1,
    [switch]$Urgent,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
[Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false)
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$RootDir = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $RootDir 'core\NotifyCore.psm1') -Force

$settings = Get-WatchSettings
$secrets = Get-WatchSecrets
$knownSecrets = Get-KnownSecretValues -Secrets $secrets

$fallbackProject = if ($settings.agents.Contains($AgentId)) { [string]$settings.agents[$AgentId].name } else { $AgentId }
$projectName = if (-not [string]::IsNullOrWhiteSpace($Project)) {
    Resolve-ProjectName -Cwd $Project -FallbackName $fallbackProject -Settings $settings -KnownSecrets $knownSecrets
}
else {
    Resolve-ProjectName -Cwd (Get-Location).Path -FallbackName $fallbackProject -Settings $settings -KnownSecrets $knownSecrets
}

$watchGoal = Get-WatchTaskGoal -TaskGoal (Get-TaskGoal -Prompt $Goal -KnownSecrets $knownSecrets -MaxLength ([int]$settings.watch.maxGoalStorageLen)) -MaximumWatchGoalLength ([int]$settings.watch.maxWatchGoalLength)
$timeText = (Get-Date).ToString('HH:mm')

$statusShort = '✅已完成'
$statusLine = '状态：任务已完成'
$isUrgent = [bool]$Urgent
switch ($Status) {
    'failed'     { $statusShort = '❌已失败'; $statusLine = '状态：任务执行失败'; $isUrgent = $true }
    'permission' { $statusShort = '🔐需授权'; $statusLine = '状态：需要授权';     $isUrgent = $true }
    'choice'     { $statusShort = '👤需选择'; $statusLine = '状态：需要你选择';   $isUrgent = $true }
    'input'      { $statusShort = '👤需输入'; $statusLine = '状态：需要你输入';   $isUrgent = $true }
    'info'       { $statusShort = '📬提醒';   $statusLine = '状态：状态提醒' }
}

$title = Format-WatchTitle -AgentId $AgentId -ProjectName $projectName -StatusShort $statusShort -Settings $settings
$lines = @($statusLine, "目标：$watchGoal", "时间：$timeText")
if (-not [string]::IsNullOrWhiteSpace($Action)) {
    $lines += "操作：$Action"
}

$isDryRun = [bool]$DryRun -or ($env:AI_WATCH_DRY_RUN -eq '1')
$result = Invoke-WatchNotification `
    -AgentId $AgentId `
    -EventName ("Generic:$Status") `
    -Title $title `
    -MessageLines $lines `
    -SessionKey $SessionKey `
    -DurationSeconds $DurationSeconds `
    -Urgent $isUrgent `
    -DryRun $isDryRun `
    -Settings $settings

exit 0
