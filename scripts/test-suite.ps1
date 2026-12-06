# AI Watch Notify - 全套语法检查与离线 Dry-Run 回归测试（不发送真实推送）
$ErrorActionPreference = 'Stop'
[Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false)
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$RootDir = Split-Path -Parent $PSScriptRoot
$passed = 0
$failed = 0

function Assert-True {
    param([bool]$Condition, [string]$Name)
    if ($Condition) {
        Write-Host "[PASS] $Name" -ForegroundColor Green
        $script:passed++
    }
    else {
        Write-Host "[FAIL] $Name" -ForegroundColor Red
        $script:failed++
    }
}

Write-Host '=== 1. PowerShell 5.1 语法静态检查 ===' -ForegroundColor Cyan
$psFiles = @(
    'core\NotifyCore.psm1',
    'core\Providers.psm1',
    'core\AgentManager.psm1',
    'core\Updater.psm1',
    'adapters\claude-code.ps1',
    'adapters\codex-desktop.ps1',
    'adapters\antigravity.ps1',
    'adapters\generic-cli.ps1',
    'claude-pushover\pushover-notify.ps1',
    'codex-pushover\codex-pushover-notify.ps1',
    'watch-notify.ps1',
    'scripts\test-suite.ps1'
)
foreach ($rel in $psFiles) {
    $full = Join-Path $RootDir $rel
    $tokens = $null
    $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($full, [ref]$tokens, [ref]$errors)
    Assert-True -Condition ($errors.Count -eq 0) -Name "语法检查: $rel (errors=$($errors.Count))"
}

Write-Host "`n=== 2. 核心功能单元测试（脱敏 / 多行保留 / 短目标 / 安静时段）===" -ForegroundColor Cyan
Import-Module (Join-Path $RootDir 'core\NotifyCore.psm1') -Force
Import-Module (Join-Path $RootDir 'core\Providers.psm1') -Force
Import-Module (Join-Path $RootDir 'core\AgentManager.psm1') -Force
Import-Module (Join-Path $RootDir 'core\Updater.psm1') -Force

$redacted = Protect-Text -Value 'api_key=sk-1234567890abcdef1234 Bearer eyJabc123 ```code```' -KnownSecrets @('MY_SECRET_123')
Assert-True -Condition ($redacted -notmatch 'sk-1234567890' -and $redacted -notmatch 'eyJabc123' -and $redacted -notmatch 'code') -Name '敏感凭据与代码块脱敏'

$multi = Protect-MultilineText -Value "状态：任务已完成`n目标：重构测试`n时间：17:00" -KnownSecrets $null
Assert-True -Condition (($multi -split "`n").Count -eq 3) -Name '多行正文换行完整保留（修复 Codex 换行折叠）'

$goal = Get-TaskGoal -Prompt "优化通知架构`n保留：`n关键节点`n错误提醒`n忽略：`n普通读文件" -KnownSecrets $null
$watchGoal = Get-WatchTaskGoal -TaskGoal $goal -MaximumWatchGoalLength 28
Assert-True -Condition ($watchGoal.Length -le 28 -and $watchGoal -match '优化通知架构') -Name "手表短目标截断正常 ($watchGoal)"

Write-Host "`n=== 3. 适配器离线 Dry-Run 端到端测试（通过兼容薄壳入口）===" -ForegroundColor Cyan
function Invoke-ScriptWithStdin {
    param([string]$ScriptPath, [string]$JsonInput, [hashtable]$EnvVars)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ScriptPath`""
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
    foreach ($k in $EnvVars.Keys) {
        $psi.EnvironmentVariables[$k] = $EnvVars[$k]
    }
    $proc = [System.Diagnostics.Process]::Start($psi)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($JsonInput)
    $proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $proc.StandardInput.Close()
    $stdout = $proc.StandardOutput.ReadToEnd()
    $stderr = $proc.StandardError.ReadToEnd()
    $proc.WaitForExit(15000) | Out-Null
    return [ordered]@{ ExitCode = $proc.ExitCode; Stdout = $stdout; Stderr = $stderr }
}

$testSession = "dryrun-test-$([Guid]::NewGuid().ToString('N'))"
$claudeWrapper = Join-Path $RootDir 'claude-pushover\pushover-notify.ps1'
$codexWrapper = Join-Path $RootDir 'codex-pushover\codex-pushover-notify.ps1'
$claudeLog = Join-Path $RootDir 'claude-pushover\logs\pushover-notify.log'
$codexLog = Join-Path $RootDir 'codex-pushover\logs\codex-pushover-notify.log'

# Claude UserPromptSubmit -> Stop -> AskUserQuestion -> StopFailure
$r1 = Invoke-ScriptWithStdin -ScriptPath $claudeWrapper -JsonInput (@{ hook_event_name = 'UserPromptSubmit'; session_id = $testSession; prompt = '测试重构后的手表通知系统' } | ConvertTo-Json -Compress) -EnvVars @{ AI_WATCH_DRY_RUN = '1' }
$r2 = Invoke-ScriptWithStdin -ScriptPath $claudeWrapper -JsonInput (@{ hook_event_name = 'Stop'; session_id = $testSession; cwd = 'E:\Work\佳明配置'; last_assistant_message = '后续：请查看手表效果' } | ConvertTo-Json -Compress) -EnvVars @{ AI_WATCH_DRY_RUN = '1' }
$r3 = Invoke-ScriptWithStdin -ScriptPath $claudeWrapper -JsonInput (@{ hook_event_name = 'PreToolUse'; session_id = $testSession; cwd = 'E:\Work\佳明配置'; tool_name = 'AskUserQuestion' } | ConvertTo-Json -Compress) -EnvVars @{ AI_WATCH_DRY_RUN = '1' }
$r4 = Invoke-ScriptWithStdin -ScriptPath $claudeWrapper -JsonInput (@{ hook_event_name = 'StopFailure'; session_id = $testSession; cwd = 'E:\Work\佳明配置'; error = 'API request timed out' } | ConvertTo-Json -Compress) -EnvVars @{ AI_WATCH_DRY_RUN = '1' }
Assert-True -Condition ($r1.ExitCode -eq 0 -and $r2.ExitCode -eq 0 -and $r3.ExitCode -eq 0 -and $r4.ExitCode -eq 0) -Name 'Claude 兼容入口全事件退出码为 0'

$claudeTail = (Get-Content -LiteralPath $claudeLog -Tail 5 -Encoding UTF8) -join "`n"
Assert-True -Condition ($claudeTail -match 'status=dry-run' -and $claudeTail -match 'API接口超时') -Name 'Claude Dry-Run 日志记录正确'

# Codex UserPromptSubmit -> Stop (验证多行分隔符 | 且去重生效)
$codexSession = "dryrun-codex-$([Guid]::NewGuid().ToString('N'))"
$c1 = Invoke-ScriptWithStdin -ScriptPath $codexWrapper -JsonInput (@{ hook_event_name = 'UserPromptSubmit'; session_id = $codexSession; prompt = '测试 Codex 多行通知' } | ConvertTo-Json -Compress) -EnvVars @{ AI_WATCH_DRY_RUN = '1' }
$c2 = Invoke-ScriptWithStdin -ScriptPath $codexWrapper -JsonInput (@{ hook_event_name = 'Stop'; session_id = $codexSession; turn_id = 'turn-1'; cwd = 'E:\Work\佳明配置'; status = 'completed' } | ConvertTo-Json -Compress) -EnvVars @{ AI_WATCH_DRY_RUN = '1' }
$c3 = Invoke-ScriptWithStdin -ScriptPath $codexWrapper -JsonInput (@{ hook_event_name = 'Stop'; session_id = $codexSession; turn_id = 'turn-1'; cwd = 'E:\Work\佳明配置'; status = 'completed' } | ConvertTo-Json -Compress) -EnvVars @{ AI_WATCH_DRY_RUN = '1' }
Assert-True -Condition ($c1.ExitCode -eq 0 -and $c2.ExitCode -eq 0 -and $c3.ExitCode -eq 0) -Name 'Codex 兼容入口全事件退出码为 0'

$codexTail = (Get-Content -LiteralPath $codexLog -Tail 4 -Encoding UTF8) -join "`n"
Assert-True -Condition ($codexTail -match '状态：任务已完成 \| 目标：' -and $codexTail -match '重复事件已忽略') -Name 'Codex 多行排版恢复且重复事件去重生效'

# Antigravity PreInvocation -> PreToolUse(ask_question) -> Stop (校验 stdout 必须是合法 JSON)
$agyAdapter = Join-Path $RootDir 'adapters\antigravity.ps1'
$agySession = "dryrun-agy-$([Guid]::NewGuid().ToString('N'))"
$a1 = Invoke-ScriptWithStdin -ScriptPath $agyAdapter -JsonInput (@{ hookEventName = 'PreInvocation'; conversationId = $agySession; invocationNum = 1; cwd = 'E:\Work\佳明配置'; lastUserInput = '接入 Antigravity 手表通知' } | ConvertTo-Json -Compress) -EnvVars @{ AI_WATCH_DRY_RUN = '1' }
$a2 = Invoke-ScriptWithStdin -ScriptPath $agyAdapter -JsonInput (@{ hookEventName = 'PreToolUse'; conversationId = $agySession; stepIdx = 2; cwd = 'E:\Work\佳明配置'; toolCall = @{ name = 'ask_question' } } | ConvertTo-Json -Compress) -EnvVars @{ AI_WATCH_DRY_RUN = '1' }
$a3 = Invoke-ScriptWithStdin -ScriptPath $agyAdapter -JsonInput (@{ hookEventName = 'Stop'; conversationId = $agySession; executionNum = 1; cwd = 'E:\Work\佳明配置'; terminationReason = 'NO_TOOL_CALL' } | ConvertTo-Json -Compress) -EnvVars @{ AI_WATCH_DRY_RUN = '1' }
$a1JsonOk = $false; $a2JsonOk = $false; $a3JsonOk = $false
try { $null = ($a1.Stdout | ConvertFrom-Json); $a1JsonOk = $true } catch {}
try { $o2 = ($a2.Stdout | ConvertFrom-Json); $a2JsonOk = ($o2.decision -eq 'allow') } catch {}
try { $o3 = ($a3.Stdout | ConvertFrom-Json); $a3JsonOk = ($o3.decision -eq 'allow') } catch {}
Assert-True -Condition ($a1.ExitCode -eq 0 -and $a2.ExitCode -eq 0 -and $a3.ExitCode -eq 0 -and $a1JsonOk -and $a2JsonOk -and $a3JsonOk) -Name 'Antigravity 适配器全事件通过且 stdout 返回合法 JSON'

# 清理本次测试产生的临时状态文件
foreach ($pair in @(
    @((Join-Path $RootDir 'claude-pushover\state'), $testSession),
    @((Join-Path $RootDir 'codex-pushover\state'), $codexSession),
    @((Join-Path $RootDir 'state\antigravity'), $agySession)
)) {
    $sp = Get-StatePath -StateDirectory $pair[0] -SessionKey $pair[1]
    if ($null -ne $sp -and (Test-Path -LiteralPath $sp)) {
        Remove-Item -LiteralPath $sp -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "`n=== 4. 一键自动接入 / 卸载沙箱回归测试（不改动真实系统配置）===" -ForegroundColor Cyan
$sandbox = Join-Path $env:TEMP ("ai-watch-sandbox-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $sandbox -Force | Out-Null
try {
    # Claude Code 沙箱合并 + 保留已有策略 + 卸载
    $claudeFake = Join-Path $sandbox 'managed-settings.json'
    '{"existingPolicy": true, "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "other.exe"}]}]}}' | Set-Content -LiteralPath $claudeFake -Encoding UTF8
    $resC = Install-AgentHook -AgentId 'claude-code' -TargetPathOverride $claudeFake
    $afterC = (Get-Content -LiteralPath $claudeFake -Raw -Encoding UTF8) | ConvertFrom-Json
    Assert-True -Condition ($resC.Success -and $afterC.existingPolicy -eq $true -and $afterC.hooks.Stop.Count -eq 2) -Name 'Claude 一键接入安全合并并保留已有策略'
    $resCU = Uninstall-AgentHook -AgentId 'claude-code' -TargetPathOverride $claudeFake
    $afterCU = (Get-Content -LiteralPath $claudeFake -Raw -Encoding UTF8) | ConvertFrom-Json
    Assert-True -Condition ($resCU.Success -and $afterCU.existingPolicy -eq $true -and $afterCU.hooks.Stop.Count -eq 1) -Name 'Claude 一键卸载仅移除本工具条目'

    # Antigravity 沙箱合并 + 卸载
    $agyFake = Join-Path $sandbox 'hooks.json'
    '{"other-hook": {"enabled": true}}' | Set-Content -LiteralPath $agyFake -Encoding UTF8
    $resA = Install-AgentHook -AgentId 'antigravity' -TargetPathOverride $agyFake
    $afterA = (Get-Content -LiteralPath $agyFake -Raw -Encoding UTF8) | ConvertFrom-Json
    Assert-True -Condition ($resA.Success -and $null -ne $afterA.'other-hook' -and $null -ne $afterA.'ai-watch-notify') -Name 'Antigravity 一键接入安全合并并保留其他 Hook'
    $resAU = Uninstall-AgentHook -AgentId 'antigravity' -TargetPathOverride $agyFake
    $afterAU = (Get-Content -LiteralPath $agyFake -Raw -Encoding UTF8) | ConvertFrom-Json
    Assert-True -Condition ($resAU.Success -and $null -ne $afterAU.'other-hook' -and $null -eq $afterAU.PSObject.Properties['ai-watch-notify']) -Name 'Antigravity 一键卸载干净无残留'

    # Codex 沙箱合并 + 保留已有规则 + 卸载
    $codexFakeDir = Join-Path $sandbox 'codex'
    New-Item -ItemType Directory -Path $codexFakeDir -Force | Out-Null
    '# existing_rule = true' | Set-Content -LiteralPath (Join-Path $codexFakeDir 'requirements.toml') -Encoding UTF8
    $resX = Install-AgentHook -AgentId 'codex-desktop' -TargetPathOverride $codexFakeDir
    $reqRaw = [string](Get-Content -LiteralPath (Join-Path $codexFakeDir 'requirements.toml') -Raw -Encoding UTF8)
    Assert-True -Condition ($resX.Success -and $reqRaw -match 'existing_rule' -and $reqRaw -match 'ai-watch-notify start' -and $reqRaw -match 'codex-desktop\.ps1') -Name 'Codex 一键接入生成托管配置与标记块'
    $resXU = Uninstall-AgentHook -AgentId 'codex-desktop' -TargetPathOverride $codexFakeDir
    $reqAfter = [string](Get-Content -LiteralPath (Join-Path $codexFakeDir 'requirements.toml') -Raw -Encoding UTF8)
    Assert-True -Condition ($resXU.Success -and $reqAfter -match 'existing_rule' -and $reqAfter -notmatch 'ai-watch-notify start') -Name 'Codex 一键卸载移除标记块并保留已有规则'

    # Cursor 沙箱合并 + 卸载 & 目录清单校验
    $cursorFake = Join-Path $sandbox 'cursor-hooks.json'
    '{"version": 1, "hooks": {"stop": [{"command": "echo keep"}]}}' | Set-Content -LiteralPath $cursorFake -Encoding UTF8
    $resCur = Install-AgentHook -AgentId 'cursor' -TargetPathOverride $cursorFake
    $afterCur = (Get-Content -LiteralPath $cursorFake -Raw -Encoding UTF8) | ConvertFrom-Json
    Assert-True -Condition ($resCur.Success -and $afterCur.hooks.stop.Count -eq 2) -Name 'Cursor 一键接入安全合并并保留原有 stop Hook'
    $resCurU = Uninstall-AgentHook -AgentId 'cursor' -TargetPathOverride $cursorFake
    $afterCurU = (Get-Content -LiteralPath $cursorFake -Raw -Encoding UTF8) | ConvertFrom-Json
    Assert-True -Condition ($resCurU.Success -and $afterCurU.hooks.stop.Count -eq 1) -Name 'Cursor 一键卸载仅移除本工具条目'
    Assert-True -Condition ((Get-AgentCatalog).Count -ge 12) -Name '常见智能体目录清单已加载 (12+ 项)'

    # 多推送通道状态检测（5 个内置 Provider：Bark / PushPlus / ntfy / Pushover / Webhook）
    $fakeSecrets = [ordered]@{
        bark     = [ordered]@{ deviceKey = 'real-bark-key'; serverUrl = 'https://api.day.app' }
        pushplus = [ordered]@{ token = 'real-pp-token' }
        ntfy     = [ordered]@{ topic = 'my-watch-topic'; serverUrl = 'https://ntfy.sh'; token = '' }
        pushover = [ordered]@{ enabled = $false; token = ''; user = '' }
        webhook  = [ordered]@{ url = ''; authHeader = '' }
    }
    $provList = Get-ProviderStatusSummary -Settings (Get-DefaultSettings) -Secrets $fakeSecrets
    Assert-True -Condition ($provList.Count -eq 5 -and (Test-PushPlusConfigured -Secrets $fakeSecrets) -and (Test-NtfyConfigured -Secrets $fakeSecrets)) -Name '5 大推送通道注册与配置检测正常 (Bark/PushPlus/ntfy/Pushover/Webhook)'

    # 自动更新模块版本比对单元测试
    $localVer = Get-LocalAppVersion
    $cmpNewer = Compare-SemVer -VersionA 'v2.2.0' -VersionB '2.1.0'
    $cmpSame  = Compare-SemVer -VersionA 'v2.1.0' -VersionB '2.1.0'
    Assert-True -Condition (-not [string]::IsNullOrWhiteSpace($localVer) -and $cmpNewer -gt 0 -and $cmpSame -eq 0) -Name "自动更新版本读取与 SemVer 比对正常 (local=v$localVer)"

    # 标题格式与 Bark Logo 图标单元测试（Bark 有官方 Logo 时不带 🟠/🟢/🚀，其他通道保留）
    $barkSettings = Get-DefaultSettings
    $barkSettings.activeProvider = 'bark'
    $poSettings = Get-DefaultSettings
    $poSettings.activeProvider = 'pushover'
    $tBark   = Format-WatchTitle -AgentId 'antigravity' -ProjectName '佳明配置' -StatusShort '✅已完成' -Settings $barkSettings
    $tClaude = Format-WatchTitle -AgentId 'claude-code' -ProjectName '佳明配置' -StatusShort '✅已完成' -Settings $poSettings
    $tCodex  = Format-WatchTitle -AgentId 'codex-desktop' -ProjectName 'Q-Solver' -StatusShort '🔐需授权' -Settings $poSettings
    $pAgy    = Get-AgentDisplayProfile -AgentId 'antigravity'
    Assert-True -Condition ($tBark -eq '佳明配置 · ✅已完成' -and $tClaude -eq '🟠 佳明配置 · ✅已完成' -and $tCodex -eq '🟢 Q-Solver · 🔐需授权' -and $pAgy.IconUrl -match '^https://cdn\.jsdelivr\.net/') -Name "Bark 无冗余符号标题 + 官方 Logo 与非 Bark 三段式标题正常 ($tBark | $tClaude)"
}
finally {
    Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "`n================ 测试汇总 ================" -ForegroundColor Cyan
Write-Host ("通过: {0} | 失败: {1}" -f $passed, $failed) -ForegroundColor $(if ($failed -eq 0) { 'Green' } else { 'Red' })
if ($failed -gt 0) { exit 1 }
exit 0
