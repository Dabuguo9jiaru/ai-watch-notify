# AI Watch Notify - 终端控制面板 & CLI 管理入口（兼容 Windows PowerShell 5.1）
param(
    [Parameter(Position = 0)]
    [ValidateSet('', 'menu', 'status', 'test', 'cleanup', 'send', 'install', 'uninstall', 'update', 'check-update')]
    [string]$Command = 'menu',
    [string]$AgentId = 'custom',
    [string]$Status = 'completed',
    [string]$Project = '',
    [string]$Goal = '控制台测试通知',
    [switch]$Urgent,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
[Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false)
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$RootDir = $PSScriptRoot
Import-Module (Join-Path $RootDir 'core\NotifyCore.psm1') -Force
Import-Module (Join-Path $RootDir 'core\Providers.psm1') -Force
Import-Module (Join-Path $RootDir 'core\AgentManager.psm1') -Force
Import-Module (Join-Path $RootDir 'core\Updater.psm1') -Force

function Show-Dashboard {
    $settings = Get-WatchSettings
    $secrets = Get-WatchSecrets
    $providers = Get-ProviderStatusSummary -Settings $settings -Secrets $secrets
    $agents = Get-RegisteredAgents -Settings $settings

    $activeProviderObj = $providers | Where-Object { $_.Active } | Select-Object -First 1
    $activeLabel = if ($null -ne $activeProviderObj) {
        if ($activeProviderObj.Configured) { "$($activeProviderObj.Name) [就绪]" }
        elseif ($settings.activeProvider -eq 'bark' -and [bool]$settings.fallbackToLegacyPushover -and (Test-PushoverConfigured -Secrets $secrets)) {
            "Bark [未填 Key，当前自动回退 Pushover 运行]"
        }
        else { "$($activeProviderObj.Name) [未配置]" }
    }
    else { $settings.activeProvider }

    $qh = $settings.filters.quietHours
    $qhText = if ([bool]$qh.enabled) { "开启 ($($qh.start)-$($qh.end))" } else { '关闭' }
    $minSec = [int]$settings.filters.minDurationSeconds
    $minSecText = if ($minSec -gt 0) { "${minSec}秒" } else { '不限制' }

    $localVer = Get-LocalAppVersion
    $updateInfo = Check-AppUpdate

    Write-Host ''
    Write-Host ("================ AI Watch Notify v{0} 终端控制台 ================" -f $localVer) -ForegroundColor Cyan
    if ($updateInfo.HasUpdate) {
        Write-Host ("🔔 发现新版本 v{0}（当前 v{1}），选择菜单 [6] 或运行 watch-notify update 一键更新！" -f $updateInfo.LatestVersion, $updateInfo.LocalVersion) -ForegroundColor Black -BackgroundColor Yellow
    }
    Write-Host ("主推送通道 : {0}" -f $activeLabel) -ForegroundColor Yellow
    Write-Host ("过滤策略   : 安静时段={0} | 最短耗时={1} | 去重={2} | 手表目标≤{3}字" -f $qhText, $minSecText, ([bool]$settings.filters.dedupEnabled), $settings.watch.maxWatchGoalLength)
    Write-Host ("自动维护   : 日志保留 {0} 天 | 会话状态保留 {1} 天" -f $settings.maintenance.logRetentionDays, $settings.maintenance.stateRetentionDays)
    Write-Host '------------------------------------------------------------' -ForegroundColor DarkGray
    Write-Host '已纳管智能体：' -ForegroundColor Green

    $idx = 1
    foreach ($a in $agents) {
        $flag = if ($a.Enabled) { '● 启用' } else { '○ 停用' }
        $color = if ($a.Enabled) { 'White' } else { 'DarkGray' }
        Write-Host ("  [{0}] {1,-15} {2} | {3,-20} | 今日发送:{4,-3} | 最近:{5}" -f $idx, $a.Name, $flag, $a.StatusText, $a.TodaySent, $a.LastEvent) -ForegroundColor $color
        $idx++
    }
    Write-Host '============================================================' -ForegroundColor Cyan
}

function Invoke-AgentMenu {
    while ($true) {
        $settings = Get-WatchSettings
        $agents = Get-RegisteredAgents -Settings $settings
        Write-Host ''
        Write-Host '--- 智能体管理 ---' -ForegroundColor Cyan
        Write-Host '  1. 从常见智能体目录一键添加 / 接入（无需手动输入）'
        Write-Host '  2. 一键卸载已接入智能体的 Hook'
        Write-Host '  3. 启用 / 停用指定智能体通知'
        Write-Host '  4. 查看指定智能体的接入命令 / Hook 路径'
        Write-Host '  5. 删除已添加的非核心智能体'
        Write-Host '  0. 返回主菜单'
        $choice = Read-Host '请选择'

        switch ($choice) {
            '1' {
                $catalog = Get-AgentCatalog
                Write-Host ''
                Write-Host '=== 常见智能体目录清单 ===' -ForegroundColor Cyan
                for ($i = 0; $i -lt $catalog.Count; $i++) {
                    $item = $catalog[$i]
                    $added = if ($settings.agents.Contains($item.Id)) { '[已纳管]' } else { '[未添加]' }
                    $modeTag = if ($item.InstallMode -eq 'auto') { '一键自动写配置' } else { '纳管+命令指引' }
                    $color = if ($settings.agents.Contains($item.Id)) { 'Green' } else { 'White' }
                    Write-Host ("  [{0,2}] {1,-15} {2} | {3,-10} | {4}" -f ($i + 1), $item.Name, $added, $modeTag, $item.Description) -ForegroundColor $color
                }
                Write-Host '  [ M] 不在清单中？手动输入新增自定义智能体' -ForegroundColor Yellow
                $pick = (Read-Host '输入编号直接接入，或输入 M 手动新增（回车取消）').Trim()

                if ($pick -match '^[mM]$') {
                    $id = Read-Host '输入新智能体 ID（英文/数字，例如 openclaw、train-job）'
                    $name = Read-Host '输入显示名称（例如 OpenClaw、模型训练）'
                    try {
                        $createdId = Add-CustomAgent -AgentId $id -DisplayName $name -Settings $settings
                        Write-Host "已新增自定义智能体 [$createdId]！" -ForegroundColor Green
                        Write-Host (Get-AgentIntegrationSnippet -AgentId $createdId) -ForegroundColor Gray
                    }
                    catch {
                        Write-Host ("新增失败：{0}" -f $_.Exception.Message) -ForegroundColor Red
                    }
                }
                elseif ($pick -match '^\d+$' -and [int]$pick -ge 1 -and [int]$pick -le $catalog.Count) {
                    $target = $catalog[[int]$pick - 1]
                    $res = Add-AgentFromCatalog -AgentId $target.Id -Settings $settings
                    if ($res.Success) {
                        Write-Host ("操作成功：{0}" -f $res.Message) -ForegroundColor Green
                        if ($res.Contains('Backup') -and -not [string]::IsNullOrWhiteSpace([string]$res.Backup)) {
                            Write-Host ("已备份原配置：{0}" -f $res.Backup) -ForegroundColor Gray
                        }
                        if ($res.Contains('Snippet') -and -not [string]::IsNullOrWhiteSpace([string]$res.Snippet)) {
                            Write-Host $res.Snippet -ForegroundColor Yellow
                        }
                    }
                    else {
                        Write-Host ("未能自动接入：{0}" -f $res.Message) -ForegroundColor Yellow
                    }
                }
            }
            '2' {
                $builtins = @($agents | Where-Object { $_.Type -eq 'builtin' })
                for ($i = 0; $i -lt $builtins.Count; $i++) {
                    Write-Host ("  [{0}] {1,-15} | 当前状态: {2}" -f ($i + 1), $builtins[$i].Name, $builtins[$i].StatusText)
                }
                $pick = Read-Host '输入要卸载 Hook 的编号（回车取消）'
                if ($pick -match '^\d+$' -and [int]$pick -ge 1 -and [int]$pick -le $builtins.Count) {
                    $target = $builtins[[int]$pick - 1]
                    $res = Uninstall-AgentHook -AgentId $target.Id -Settings $settings
                    if ($res.Success) {
                        Write-Host ("卸载完成：{0}" -f $res.Message) -ForegroundColor Green
                    }
                    else {
                        Write-Host ("卸载失败：{0}" -f $res.Message) -ForegroundColor Red
                    }
                }
            }
            '3' {
                for ($i = 0; $i -lt $agents.Count; $i++) {
                    $st = if ($agents[$i].Enabled) { '启用' } else { '停用' }
                    Write-Host ("  [{0}] {1} ({2}) - 当前:{3}" -f ($i + 1), $agents[$i].Name, $agents[$i].Id, $st)
                }
                $pick = Read-Host '输入编号切换启用/停用（回车取消）'
                if ($pick -match '^\d+$' -and [int]$pick -ge 1 -and [int]$pick -le $agents.Count) {
                    $target = $agents[[int]$pick - 1]
                    $nextState = -not [bool]$target.Enabled
                    Set-AgentEnabled -AgentId $target.Id -Enabled $nextState -Settings $settings
                    Write-Host ("已将 [{0}] 设置为：{1}" -f $target.Name, $(if ($nextState) { '启用' } else { '停用' })) -ForegroundColor Green
                }
            }
            '4' {
                for ($i = 0; $i -lt $agents.Count; $i++) {
                    Write-Host ("  [{0}] {1} ({2})" -f ($i + 1), $agents[$i].Name, $agents[$i].Id)
                }
                $pick = Read-Host '输入编号查看接入指引（回车取消）'
                if ($pick -match '^\d+$' -and [int]$pick -ge 1 -and [int]$pick -le $agents.Count) {
                    $target = $agents[[int]$pick - 1]
                    Write-Host ''
                    Write-Host (Get-AgentIntegrationSnippet -AgentId $target.Id) -ForegroundColor Yellow
                }
            }
            '5' {
                $removable = @($agents | Where-Object { $_.Id -notin @('claude-code', 'codex-desktop', 'antigravity') })
                if ($removable.Count -eq 0) {
                    Write-Host '当前没有可移除的扩展智能体。' -ForegroundColor Yellow
                    continue
                }
                for ($i = 0; $i -lt $removable.Count; $i++) {
                    Write-Host ("  [{0}] {1} ({2})" -f ($i + 1), $removable[$i].Name, $removable[$i].Id)
                }
                $pick = Read-Host '输入要移除的编号（回车取消）'
                if ($pick -match '^\d+$' -and [int]$pick -ge 1 -and [int]$pick -le $removable.Count) {
                    $target = $removable[[int]$pick - 1]
                    $settings.agents.Remove($target.Id)
                    Save-WatchSettings -Settings $settings
                    Write-Host ("已从管理列表移除 [{0}]。" -f $target.Id) -ForegroundColor Green
                }
            }
            '0' { return }
        }
    }
}

function Invoke-ProviderMenu {
    while ($true) {
        $settings = Get-WatchSettings
        $secrets = Get-WatchSecrets
        $providers = Get-ProviderStatusSummary -Settings $settings -Secrets $secrets

        Write-Host ''
        Write-Host '--- 推送通道管理 ---' -ForegroundColor Cyan
        foreach ($p in $providers) {
            $mark = if ($p.Active) { '★ 主通道' } else { '  备用  ' }
            $cfgState = if ($p.Configured) { '已配置' } else { '未配置' }
            Write-Host ("  {0} | {1,-32} | {2}" -f $mark, $p.Name, $cfgState)
        }
        Write-Host ''
        Write-Host '  1. 配置 Bark Key（iPhone 无限免费，推荐）'
        Write-Host '  2. 配置 PushPlus Token（微信服务号接收，实名 200 条/天）'
        Write-Host '  3. 配置 ntfy Topic（iOS/安卓 开源跨平台）'
        Write-Host '  4. 切换主通道为 Pushover（兼容现有凭据）'
        Write-Host '  5. 配置自定义 Webhook'
        Write-Host '  6. 调整 Bark 铃声 / 分组名称'
        Write-Host '  0. 返回主菜单'
        $choice = Read-Host '请选择'

        switch ($choice) {
            '1' {
                Write-Host '提示：在 iPhone 打开 Bark App 首页，直接复制任意示例推送链接（如 https://api.day.app/22位短Key/这里改成...），注意不要复制设置里的 64 位 DeviceToken。' -ForegroundColor Gray
                $barkInput = Read-Host '请输入 Bark 推送 URL 或 22 位短 Key（回车取消）'
                if (-not [string]::IsNullOrWhiteSpace($barkInput)) {
                    $trimmed = $barkInput.Trim()
                    $parsedKey = $trimmed
                    $parsedServer = if ([string]::IsNullOrWhiteSpace([string]$secrets.bark.serverUrl)) { 'https://api.day.app' } else { [string]$secrets.bark.serverUrl }
                    if ($trimmed -match '^(https?://[^/]+(?::\d+)?)/([^/?#]+)') {
                        $parsedServer = $Matches[1]
                        $parsedKey = $Matches[2]
                    }
                    if ($parsedKey -match '^[0-9a-fA-F]{64}$') {
                        Write-Host '检测到你输入的是 64 位十六进制 APNs DeviceToken，而非 Bark 推送 Key！' -ForegroundColor Red
                        Write-Host '请打开 Bark App 首页，点击“复制地址/复制”，粘贴形如 https://api.day.app/AbCdEf123456.../ 的链接。' -ForegroundColor Yellow
                        continue
                    }
                    $secrets.bark.serverUrl = $parsedServer
                    $secrets.bark.deviceKey = $parsedKey
                    Save-WatchSecrets -Secrets $secrets
                    $settings.activeProvider = 'bark'
                    Save-WatchSettings -Settings $settings
                    Write-Host 'Bark 凭据已保存到 config\secrets.json（已忽略 Git），并将主通道切换为 Bark。' -ForegroundColor Green
                }
            }
            '2' {
                Write-Host '提示：登录 https://www.pushplus.plus/ 绑定微信并完成实名，复制 Token。' -ForegroundColor Gray
                $ppToken = Read-Host '请输入 PushPlus Token（回车取消）'
                if (-not [string]::IsNullOrWhiteSpace($ppToken)) {
                    $secrets.pushplus.token = $ppToken.Trim()
                    Save-WatchSecrets -Secrets $secrets
                    $settings.activeProvider = 'pushplus'
                    Save-WatchSettings -Settings $settings
                    Write-Host 'PushPlus Token 已保存，并将主通道切换为 PushPlus（微信接收）。' -ForegroundColor Green
                }
            }
            '3' {
                Write-Host '提示：在手机安装 ntfy App 并订阅一个唯一主题名（如 my-ai-watch-9527），或填写自建 ntfy 完整 URL。' -ForegroundColor Gray
                $ntfyInput = Read-Host '请输入 ntfy Topic 名称或完整 URL（回车取消）'
                if (-not [string]::IsNullOrWhiteSpace($ntfyInput)) {
                    $trimmed = $ntfyInput.Trim()
                    if ($trimmed -match '^(https?://[^/]+(?::\d+)?)/([^/?#]+)') {
                        $secrets.ntfy.serverUrl = $Matches[1]
                        $secrets.ntfy.topic = $Matches[2]
                    }
                    else {
                        $secrets.ntfy.topic = $trimmed
                        if ([string]::IsNullOrWhiteSpace([string]$secrets.ntfy.serverUrl)) {
                            $secrets.ntfy.serverUrl = 'https://ntfy.sh'
                        }
                    }
                    $ntfyToken = Read-Host '可选 ntfy 访问 Token（公共服务留空直接回车）'
                    $secrets.ntfy.token = $ntfyToken.Trim()
                    Save-WatchSecrets -Secrets $secrets
                    $settings.activeProvider = 'ntfy'
                    Save-WatchSettings -Settings $settings
                    Write-Host 'ntfy 已保存并设为主通道。' -ForegroundColor Green
                }
            }
            '4' {
                $settings.activeProvider = 'pushover'
                Save-WatchSettings -Settings $settings
                Write-Host '主通道已切换为 Pushover。' -ForegroundColor Green
            }
            '5' {
                $url = Read-Host '输入 Webhook URL（回车取消）'
                if (-not [string]::IsNullOrWhiteSpace($url)) {
                    $auth = Read-Host '可选 Authorization Header（留空跳过）'
                    $secrets.webhook.url = $url.Trim()
                    $secrets.webhook.authHeader = $auth.Trim()
                    Save-WatchSecrets -Secrets $secrets
                    $settings.activeProvider = 'webhook'
                    Save-WatchSettings -Settings $settings
                    Write-Host 'Webhook 已保存并设为主通道。' -ForegroundColor Green
                }
            }
            '6' {
                $grp = Read-Host ("Bark 分组名（当前: {0}，回车保留）" -f $settings.providers.bark.group)
                $snd = Read-Host ("Bark 铃声名（当前: {0}，回车保留，填 default 清除）" -f $settings.providers.bark.sound)
                if (-not [string]::IsNullOrWhiteSpace($grp)) { $settings.providers.bark.group = $grp.Trim() }
                if ($snd -eq 'default') { $settings.providers.bark.sound = '' }
                elseif (-not [string]::IsNullOrWhiteSpace($snd)) { $settings.providers.bark.sound = $snd.Trim() }
                Save-WatchSettings -Settings $settings
                Write-Host 'Bark 显示设置已更新。' -ForegroundColor Green
            }
            '0' { return }
        }
    }
}

function Invoke-PolicyMenu {
    while ($true) {
        $settings = Get-WatchSettings
        Write-Host ''
        Write-Host '--- 过滤与手表策略设置 ---' -ForegroundColor Cyan
        Write-Host ("  1. 安静时段开关与时间（当前: 启用={0}, {1}-{2}）" -f $settings.filters.quietHours.enabled, $settings.filters.quietHours.start, $settings.filters.quietHours.end)
        Write-Host ("  2. 最短任务耗时阈值（当前: {0} 秒，0=不限制）" -f $settings.filters.minDurationSeconds)
        Write-Host ("  3. 手表短目标最大字数（当前: {0} 字）" -f $settings.watch.maxWatchGoalLength)
        Write-Host '  4. 新增 / 查看项目别名映射'
        Write-Host '  0. 返回主菜单'
        $choice = Read-Host '请选择'

        switch ($choice) {
            '1' {
                $en = Read-Host '是否启用安静时段？(y/n)'
                $settings.filters.quietHours.enabled = ($en -match '^[yY1]')
                if ($settings.filters.quietHours.enabled) {
                    $s = Read-Host ("开始时间 HH:mm（当前 {0}，回车保留）" -f $settings.filters.quietHours.start)
                    $e = Read-Host ("结束时间 HH:mm（当前 {0}，回车保留）" -f $settings.filters.quietHours.end)
                    if ($s -match '^\d{2}:\d{2}$') { $settings.filters.quietHours.start = $s }
                    if ($e -match '^\d{2}:\d{2}$') { $settings.filters.quietHours.end = $e }
                }
                Save-WatchSettings -Settings $settings
                Write-Host '安静时段已更新（注：报错、授权与选择提醒不受安静时段屏蔽）。' -ForegroundColor Green
            }
            '2' {
                $sec = Read-Host '输入最短通知耗时秒数（例如 20，填 0 表示关闭）'
                if ($sec -match '^\d+$') {
                    $settings.filters.minDurationSeconds = [int]$sec
                    Save-WatchSettings -Settings $settings
                    Write-Host "已设置最短通知耗时：$sec 秒。" -ForegroundColor Green
                }
            }
            '3' {
                $len = Read-Host '输入手表短目标最大字符数（建议 20~40）'
                if ($len -match '^\d+$' -and [int]$len -ge 10 -and [int]$len -le 80) {
                    $settings.watch.maxWatchGoalLength = [int]$len
                    Save-WatchSettings -Settings $settings
                    Write-Host "已设置手表短目标上限：$len 字。" -ForegroundColor Green
                }
            }
            '4' {
                Write-Host '当前项目别名：' -ForegroundColor Yellow
                if ($settings.projectAliases.Count -eq 0) {
                    Write-Host '  （无）' -ForegroundColor Gray
                }
                else {
                    foreach ($k in $settings.projectAliases.Keys) {
                        Write-Host ("  {0}  =>  {1}" -f $k, $settings.projectAliases[$k])
                    }
                }
                $orig = Read-Host '输入原文件夹名（回车跳过新增）'
                if (-not [string]::IsNullOrWhiteSpace($orig)) {
                    $alias = Read-Host '输入手表显示的短别名'
                    if (-not [string]::IsNullOrWhiteSpace($alias)) {
                        $settings.projectAliases[$orig.Trim()] = $alias.Trim()
                        Save-WatchSettings -Settings $settings
                        Write-Host '项目别名已保存。' -ForegroundColor Green
                    }
                }
            }
            '0' { return }
        }
    }
}

function Invoke-TestMenu {
    Write-Host ''
    Write-Host '--- 测试通知 ---' -ForegroundColor Cyan
    Write-Host '  1. 运行全套离线 Dry-Run 回归测试（不发真消息）'
    Write-Host '  2. 发送一条真实测试消息到手机与 Garmin 手表'
    Write-Host '  0. 返回'
    $choice = Read-Host '请选择'
    switch ($choice) {
        '1' {
            & (Join-Path $RootDir 'scripts\test-suite.ps1')
        }
        '2' {
            $settings = Get-WatchSettings
            $testTitle = Format-WatchTitle -AgentId 'antigravity' -ProjectName 'AI Watch Notify' -StatusShort '✅测试成功' -Settings $settings
            $res = Invoke-WatchNotification `
                -AgentId 'antigravity' `
                -EventName 'ConsoleTest' `
                -Title $testTitle `
                -MessageLines @('状态：通道测试成功', '目标：验证手机与 Garmin 手表震动提醒', ("时间：{0}" -f (Get-Date -Format 'HH:mm')), '操作：手表收到即表示链路正常') `
                -Urgent $false `
                -DryRun $false `
                -Settings $settings
            if ($res.Sent) {
                Write-Host ("发送成功！使用通道: {0} | {1}" -f $res.Provider, $res.Detail) -ForegroundColor Green
            }
            else {
                Write-Host ("未发送成功：status={0} | {1}" -f $res.Status, $res.Detail) -ForegroundColor Red
            }
        }
    }
}

function Show-LogsAndCleanup {
    $settings = Get-WatchSettings
    $agents = Get-RegisteredAgents -Settings $settings
    Write-Host ''
    Write-Host '--- 日志查看与维护 ---' -ForegroundColor Cyan
    Write-Host '  1. 查看各智能体最近 10 条日志'
    Write-Host '  2. 立即清理过期日志与历史会话状态'
    Write-Host '  0. 返回'
    $choice = Read-Host '请选择'
    switch ($choice) {
        '1' {
            foreach ($a in $agents) {
                if (Test-Path -LiteralPath $a.LogPath -PathType Leaf) {
                    Write-Host ("`n[{0}] {1}" -f $a.Name, $a.LogPath) -ForegroundColor Yellow
                    Get-Content -LiteralPath $a.LogPath -Tail 10 -Encoding UTF8
                }
            }
        }
        '2' {
            $res = Invoke-MaintenanceCleanup -Settings $settings -Force
            Write-Host ("清理完成：删除过期状态文件 {0} 个，裁剪日志文件 {1} 个。" -f $res.RemovedStates, $res.TrimmedLogs) -ForegroundColor Green
        }
    }
}

# === 非交互 CLI 子命令分发 ===
switch ($Command) {
    'status' {
        Show-Dashboard
        exit 0
    }
    'test' {
        & (Join-Path $RootDir 'scripts\test-suite.ps1')
        exit $LASTEXITCODE
    }
    'cleanup' {
        $settings = Get-WatchSettings
        $res = Invoke-MaintenanceCleanup -Settings $settings -Force
        Write-Host ("清理完成：删除过期状态文件 {0} 个，裁剪日志文件 {1} 个。" -f $res.RemovedStates, $res.TrimmedLogs) -ForegroundColor Green
        exit 0
    }
    'send' {
        $genericPath = Join-Path $RootDir 'adapters\generic-cli.ps1'
        & $genericPath -AgentId $AgentId -Status $Status -Project $Project -Goal $Goal -Urgent:$Urgent -DryRun:$DryRun
        exit $LASTEXITCODE
    }
    'install' {
        $res = Install-AgentHook -AgentId $AgentId
        Write-Host $res.Message -ForegroundColor $(if ($res.Success) { 'Green' } else { 'Yellow' })
        exit $(if ($res.Success) { 0 } else { 1 })
    }
    'uninstall' {
        $res = Uninstall-AgentHook -AgentId $AgentId
        Write-Host $res.Message -ForegroundColor $(if ($res.Success) { 'Green' } else { 'Red' })
        exit $(if ($res.Success) { 0 } else { 1 })
    }
    'check-update' {
        $info = Check-AppUpdate -Force
        if (-not [string]::IsNullOrWhiteSpace($info.Error)) {
            Write-Host ("检查更新失败：{0}" -f $info.Error) -ForegroundColor Red
            exit 1
        }
        if ($info.HasUpdate) {
            Write-Host ("发现新版本：v{0}（当前 v{1}）`n发布页：{2}" -f $info.LatestVersion, $info.LocalVersion, $info.ReleaseUrl) -ForegroundColor Yellow
        }
        else {
            Write-Host ("当前已是最新版本：v{0}" -f $info.LocalVersion) -ForegroundColor Green
        }
        exit 0
    }
    'update' {
        $res = Invoke-AppUpdate -DryRun:$DryRun
        Write-Host $res.Message -ForegroundColor $(if ($res.Success) { 'Green' } else { 'Red' })
        exit $(if ($res.Success) { 0 } else { 1 })
    }
}

# === 交互式控制面板主循环 ===
while ($true) {
    Show-Dashboard
    Write-Host '操作菜单：' -ForegroundColor White
    Write-Host '  1. 智能体管理（一键自动接入 / 卸载 / 启停 / 新增）'
    Write-Host '  2. 推送通道管理（Bark / 微信 PushPlus / ntfy / Pushover / Webhook）'
    Write-Host '  3. 发送测试通知（Dry-Run 回归 / 真实测试）'
    Write-Host '  4. 过滤与手表策略（安静时段 / 最短耗时 / 项目别名）'
    Write-Host '  5. 查看最近日志 & 清理历史状态'
    Write-Host '  6. 检查更新 / 一键同步最新版本'
    Write-Host '  0. 退出'
    $cmd = Read-Host '请输入选项编号'

    switch ($cmd) {
        '1' { Invoke-AgentMenu }
        '2' { Invoke-ProviderMenu }
        '3' { Invoke-TestMenu }
        '4' { Invoke-PolicyMenu }
        '5' { Show-LogsAndCleanup }
        '6' {
            Write-Host '正在检查 GitHub 最新版本...' -ForegroundColor Cyan
            $info = Check-AppUpdate -Force
            if (-not [string]::IsNullOrWhiteSpace($info.Error)) {
                Write-Host ("检查失败：{0}" -f $info.Error) -ForegroundColor Red
            }
            elseif ($info.HasUpdate) {
                Write-Host ("发现新版本 v{0}（当前 v{1}）" -f $info.LatestVersion, $info.LocalVersion) -ForegroundColor Yellow
                if (-not [string]::IsNullOrWhiteSpace($info.ReleaseNotes)) {
                    Write-Host ("更新说明：{0}" -f $info.ReleaseNotes) -ForegroundColor Gray
                }
                $confirm = Read-Host '是否立即同步更新（本地凭据与配置完全保留）？(y/n)'
                if ($confirm -match '^[yY]') {
                    $uRes = Invoke-AppUpdate
                    Write-Host $uRes.Message -ForegroundColor $(if ($uRes.Success) { 'Green' } else { 'Red' })
                }
            }
            else {
                Write-Host ("当前已是最新版本（v{0}）。" -f $info.LocalVersion) -ForegroundColor Green
            }
        }
        '0' { break }
        default { Write-Host '无效选项，请重新输入。' -ForegroundColor Yellow }
    }
    if ($cmd -eq '0') { break }
}
