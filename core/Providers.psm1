# AI Watch Notify - 多推送通道 Provider 模块（Bark / Pushover / Webhook）
Set-StrictMode -Version Latest

function Test-BarkConfigured {
    param([System.Collections.IDictionary]$Secrets)
    if ($null -eq $Secrets -or -not $Secrets.Contains('bark')) { return $false }
    $key = [string]$Secrets.bark.deviceKey
    return (-not [string]::IsNullOrWhiteSpace($key)) -and ($key -notmatch '^(YOUR_|BARK_)')
}

function Test-PushoverConfigured {
    param([System.Collections.IDictionary]$Secrets)
    if ($null -eq $Secrets -or -not $Secrets.Contains('pushover')) { return $false }
    if ($Secrets.pushover.Contains('enabled') -and (-not [bool]$Secrets.pushover.enabled)) { return $false }
    $token = [string]$Secrets.pushover.token
    $user = [string]$Secrets.pushover.user
    return (-not [string]::IsNullOrWhiteSpace($token)) -and
           (-not [string]::IsNullOrWhiteSpace($user)) -and
           ($token -ne 'PUSHOVER_APPLICATION_TOKEN') -and
           ($user -ne 'PUSHOVER_USER_KEY')
}

function Test-PushPlusConfigured {
    param([System.Collections.IDictionary]$Secrets)
    if ($null -eq $Secrets -or -not $Secrets.Contains('pushplus')) { return $false }
    $token = [string]$Secrets.pushplus.token
    return (-not [string]::IsNullOrWhiteSpace($token)) -and ($token -notmatch '^(YOUR_|PUSHPLUS_)')
}

function Test-NtfyConfigured {
    param([System.Collections.IDictionary]$Secrets)
    if ($null -eq $Secrets -or -not $Secrets.Contains('ntfy')) { return $false }
    $topic = [string]$Secrets.ntfy.topic
    return (-not [string]::IsNullOrWhiteSpace($topic)) -and ($topic -notmatch '^(YOUR_|NTFY_)')
}

function Test-WebhookConfigured {
    param([System.Collections.IDictionary]$Secrets)
    if ($null -eq $Secrets -or -not $Secrets.Contains('webhook')) { return $false }
    $url = [string]$Secrets.webhook.url
    return (-not [string]::IsNullOrWhiteSpace($url)) -and ($url -match '^https?://')
}

function Get-ProviderStatusSummary {
    param(
        [System.Collections.IDictionary]$Settings,
        [System.Collections.IDictionary]$Secrets
    )

    return @(
        [ordered]@{
            Id         = 'bark'
            Name       = 'Bark (iPhone 无限免费)'
            Configured = Test-BarkConfigured -Secrets $Secrets
            Active     = ($Settings.activeProvider -eq 'bark')
        },
        [ordered]@{
            Id         = 'pushplus'
            Name       = 'PushPlus (微信服务号 200条/天)'
            Configured = Test-PushPlusConfigured -Secrets $Secrets
            Active     = ($Settings.activeProvider -eq 'pushplus')
        },
        [ordered]@{
            Id         = 'ntfy'
            Name       = 'ntfy (iOS/安卓 开源跨平台)'
            Configured = Test-NtfyConfigured -Secrets $Secrets
            Active     = ($Settings.activeProvider -eq 'ntfy')
        },
        [ordered]@{
            Id         = 'pushover'
            Name       = 'Pushover (兼容通道)'
            Configured = Test-PushoverConfigured -Secrets $Secrets
            Active     = ($Settings.activeProvider -eq 'pushover')
        },
        [ordered]@{
            Id         = 'webhook'
            Name       = '自定义 Webhook'
            Configured = Test-WebhookConfigured -Secrets $Secrets
            Active     = ($Settings.activeProvider -eq 'webhook')
        }
    )
}

function Send-BarkNotification {
    param(
        [string]$Title,
        [string]$Message,
        [string]$AgentId,
        [bool]$Urgent,
        [System.Collections.IDictionary]$Settings,
        [System.Collections.IDictionary]$Secrets,
        [AllowNull()][string[]]$KnownSecrets
    )

    if (-not (Test-BarkConfigured -Secrets $Secrets)) {
        return [ordered]@{ Success = $false; Skipped = $true; Provider = 'bark'; Detail = 'Bark Device Key 尚未配置' }
    }

    $barkCfg = $Settings.providers.bark
    $deviceKey = ([string]$Secrets.bark.deviceKey).Trim()
    $serverUrl = [string]$Secrets.bark.serverUrl
    if ([string]::IsNullOrWhiteSpace($serverUrl)) {
        $serverUrl = [string]$barkCfg.serverUrl
    }
    if ([string]::IsNullOrWhiteSpace($serverUrl)) {
        $serverUrl = 'https://api.day.app'
    }

    # 支持用户直接粘贴完整 Bark URL（如 https://api.day.app/xxxxxxxx/推送内容）
    if ($deviceKey -match '^(https?://[^/]+(?::\d+)?)/([^/?#]+)') {
        $serverUrl = $Matches[1]
        $deviceKey = $Matches[2]
    }
    if ($deviceKey -match '^[0-9a-fA-F]{64}$') {
        return [ordered]@{ Success = $false; Skipped = $false; Provider = 'bark'; Detail = '填成了 64 位 APNs Device Token；请在 Bark 首页复制推送 URL 中 api.day.app/ 后的短 Key（约 22 位）' }
    }
    $endpoint = $serverUrl.TrimEnd('/') + '/push'

    $groupName = if (-not [string]::IsNullOrWhiteSpace([string]$barkCfg.group)) { [string]$barkCfg.group } else { $AgentId }
    $level = if ($Urgent) { [string]$barkCfg.urgentLevel } else { [string]$barkCfg.normalLevel }
    if ([string]::IsNullOrWhiteSpace($level)) { $level = if ($Urgent) { 'timeSensitive' } else { 'active' } }

    $payload = [ordered]@{
        device_key = $deviceKey
        title      = $Title
        body       = $Message
        group      = $groupName
        level      = $level
    }
    if (Get-Command Get-AgentDisplayProfile -ErrorAction SilentlyContinue) {
        $agentProfile = Get-AgentDisplayProfile -AgentId $AgentId -Settings $Settings
        if (-not [string]::IsNullOrWhiteSpace([string]$agentProfile.IconUrl)) {
            $payload.icon = [string]$agentProfile.IconUrl
        }
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$barkCfg.sound)) {
        $payload.sound = [string]$barkCfg.sound
    }

    $timeoutSec = if ($barkCfg.Contains('timeoutSec')) { [int]$barkCfg.timeoutSec } else { 15 }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $jsonBody = $payload | ConvertTo-Json -Compress
        $utf8Bytes = [System.Text.Encoding]::UTF8.GetBytes($jsonBody)
        $response = Invoke-RestMethod `
            -Uri $endpoint `
            -Method Post `
            -ContentType 'application/json; charset=utf-8' `
            -Body $utf8Bytes `
            -TimeoutSec $timeoutSec

        if ($null -ne $response -and [int]$response.code -eq 200) {
            return [ordered]@{ Success = $true; Skipped = $false; Provider = 'bark'; Detail = ("Bark 推送成功，level={0}" -f $level) }
        }
        $msg = if ($null -ne $response -and $null -ne $response.PSObject.Properties['message']) { [string]$response.message } else { 'Bark API 未返回 200' }
        return [ordered]@{ Success = $false; Skipped = $false; Provider = 'bark'; Detail = (Protect-Text -Value $msg -KnownSecrets $KnownSecrets) }
    }
    catch {
        $errDetail = $_.Exception.Message
        try {
            if ($null -ne $_.Exception.Response) {
                $stream = $_.Exception.Response.GetResponseStream()
                if ($null -ne $stream) {
                    $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
                    $respBody = $reader.ReadToEnd()
                    $reader.Dispose()
                    if (-not [string]::IsNullOrWhiteSpace($respBody)) {
                        $errDetail = "$errDetail | $respBody"
                    }
                }
            }
        }
        catch {}
        $safeErr = Protect-Text -Value $errDetail -KnownSecrets $KnownSecrets
        return [ordered]@{ Success = $false; Skipped = $false; Provider = 'bark'; Detail = $safeErr }
    }
}

function Send-PushoverNotification {
    param(
        [string]$Title,
        [string]$Message,
        [bool]$Urgent,
        [System.Collections.IDictionary]$Settings,
        [System.Collections.IDictionary]$Secrets,
        [AllowNull()][string[]]$KnownSecrets
    )

    if (-not (Test-PushoverConfigured -Secrets $Secrets)) {
        return [ordered]@{ Success = $false; Skipped = $true; Provider = 'pushover'; Detail = 'Pushover 凭据尚未配置或已禁用' }
    }

    $poCfg = $Settings.providers.pushover
    $endpoint = if (-not [string]::IsNullOrWhiteSpace([string]$poCfg.endpoint)) { [string]$poCfg.endpoint } else { 'https://api.pushover.net/1/messages.json' }
    $timeoutSec = if ($poCfg.Contains('timeoutSec')) { [int]$poCfg.timeoutSec } else { 15 }

    $body = @{
        token   = [string]$Secrets.pushover.token
        user    = [string]$Secrets.pushover.user
        title   = $Title
        message = $Message
    }
    if ([bool]$poCfg.usePriority) {
        $body.priority = if ($Urgent) { [int]$poCfg.urgentPriority } else { [int]$poCfg.normalPriority }
    }

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $response = Invoke-RestMethod -Uri $endpoint -Method Post -Body $body -TimeoutSec $timeoutSec
        if ($null -ne $response -and [int]$response.status -eq 1) {
            return [ordered]@{ Success = $true; Skipped = $false; Provider = 'pushover'; Detail = 'Pushover 推送成功' }
        }
        return [ordered]@{ Success = $false; Skipped = $false; Provider = 'pushover'; Detail = 'Pushover API 未返回成功状态' }
    }
    catch {
        $safeErr = Protect-Text -Value $_.Exception.Message -KnownSecrets $KnownSecrets
        return [ordered]@{ Success = $false; Skipped = $false; Provider = 'pushover'; Detail = $safeErr }
    }
}

function Send-PushPlusNotification {
    param(
        [string]$Title,
        [string]$Message,
        [System.Collections.IDictionary]$Settings,
        [System.Collections.IDictionary]$Secrets,
        [AllowNull()][string[]]$KnownSecrets
    )

    if (-not (Test-PushPlusConfigured -Secrets $Secrets)) {
        return [ordered]@{ Success = $false; Skipped = $true; Provider = 'pushplus'; Detail = 'PushPlus Token 尚未配置' }
    }

    $ppCfg = $Settings.providers.pushplus
    $endpoint = if (-not [string]::IsNullOrWhiteSpace([string]$ppCfg.endpoint)) { [string]$ppCfg.endpoint } else { 'https://www.pushplus.plus/send' }
    $timeoutSec = if ($ppCfg.Contains('timeoutSec')) { [int]$ppCfg.timeoutSec } else { 15 }

    $payload = [ordered]@{
        token    = ([string]$Secrets.pushplus.token).Trim()
        title    = $Title
        content  = $Message
        template = if (-not [string]::IsNullOrWhiteSpace([string]$ppCfg.template)) { [string]$ppCfg.template } else { 'txt' }
        channel  = if (-not [string]::IsNullOrWhiteSpace([string]$ppCfg.channel)) { [string]$ppCfg.channel } else { 'wechat' }
    }

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $utf8Bytes = [System.Text.Encoding]::UTF8.GetBytes(($payload | ConvertTo-Json -Compress))
        $response = Invoke-RestMethod `
            -Uri $endpoint `
            -Method Post `
            -ContentType 'application/json; charset=utf-8' `
            -Body $utf8Bytes `
            -TimeoutSec $timeoutSec

        if ($null -ne $response -and [int]$response.code -eq 200) {
            return [ordered]@{ Success = $true; Skipped = $false; Provider = 'pushplus'; Detail = 'PushPlus 微信推送成功' }
        }
        $msg = if ($null -ne $response -and $null -ne $response.PSObject.Properties['msg']) { [string]$response.msg } else { 'PushPlus API 未返回 200' }
        return [ordered]@{ Success = $false; Skipped = $false; Provider = 'pushplus'; Detail = (Protect-Text -Value $msg -KnownSecrets $KnownSecrets) }
    }
    catch {
        $safeErr = Protect-Text -Value $_.Exception.Message -KnownSecrets $KnownSecrets
        return [ordered]@{ Success = $false; Skipped = $false; Provider = 'pushplus'; Detail = $safeErr }
    }
}

function Send-NtfyNotification {
    param(
        [string]$Title,
        [string]$Message,
        [bool]$Urgent,
        [System.Collections.IDictionary]$Settings,
        [System.Collections.IDictionary]$Secrets,
        [AllowNull()][string[]]$KnownSecrets
    )

    if (-not (Test-NtfyConfigured -Secrets $Secrets)) {
        return [ordered]@{ Success = $false; Skipped = $true; Provider = 'ntfy'; Detail = 'ntfy Topic 尚未配置' }
    }

    $ntfyCfg = $Settings.providers.ntfy
    $topic = ([string]$Secrets.ntfy.topic).Trim()
    $serverUrl = [string]$Secrets.ntfy.serverUrl
    if ([string]::IsNullOrWhiteSpace($serverUrl)) { $serverUrl = [string]$ntfyCfg.serverUrl }
    if ([string]::IsNullOrWhiteSpace($serverUrl)) { $serverUrl = 'https://ntfy.sh' }

    # 支持直接粘贴完整 ntfy URL（如 https://ntfy.sh/my-topic）
    if ($topic -match '^(https?://[^/]+(?::\d+)?)/([^/?#]+)') {
        $serverUrl = $Matches[1]
        $topic = $Matches[2]
    }
    $endpoint = $serverUrl.TrimEnd('/') + '/'
    $timeoutSec = if ($ntfyCfg.Contains('timeoutSec')) { [int]$ntfyCfg.timeoutSec } else { 15 }
    $priority = if ($Urgent) { [int]$ntfyCfg.urgentPriority } else { [int]$ntfyCfg.normalPriority }
    if ($priority -lt 1 -or $priority -gt 5) { $priority = if ($Urgent) { 4 } else { 3 } }

    $headers = @{}
    if (-not [string]::IsNullOrWhiteSpace([string]$Secrets.ntfy.token)) {
        $headers['Authorization'] = "Bearer $([string]$Secrets.ntfy.token)"
    }

    # 使用 ntfy JSON 发布接口，避免 PowerShell 5.1 Header 中文/Emoji 编码问题
    $payload = [ordered]@{
        topic    = $topic
        title    = $Title
        message  = $Message
        priority = $priority
    }

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $utf8Bytes = [System.Text.Encoding]::UTF8.GetBytes(($payload | ConvertTo-Json -Compress))
        Invoke-RestMethod `
            -Uri $endpoint `
            -Method Post `
            -Headers $headers `
            -ContentType 'application/json; charset=utf-8' `
            -Body $utf8Bytes `
            -TimeoutSec $timeoutSec | Out-Null
        return [ordered]@{ Success = $true; Skipped = $false; Provider = 'ntfy'; Detail = ("ntfy 推送成功，priority={0}" -f $priority) }
    }
    catch {
        $safeErr = Protect-Text -Value $_.Exception.Message -KnownSecrets $KnownSecrets
        return [ordered]@{ Success = $false; Skipped = $false; Provider = 'ntfy'; Detail = $safeErr }
    }
}

function Send-WebhookNotification {
    param(
        [string]$Title,
        [string]$Message,
        [string]$AgentId,
        [bool]$Urgent,
        [System.Collections.IDictionary]$Settings,
        [System.Collections.IDictionary]$Secrets,
        [AllowNull()][string[]]$KnownSecrets
    )

    if (-not (Test-WebhookConfigured -Secrets $Secrets)) {
        return [ordered]@{ Success = $false; Skipped = $true; Provider = 'webhook'; Detail = 'Webhook URL 尚未配置' }
    }

    $whCfg = $Settings.providers.webhook
    $timeoutSec = if ($whCfg.Contains('timeoutSec')) { [int]$whCfg.timeoutSec } else { 15 }
    $headers = @{}
    if (-not [string]::IsNullOrWhiteSpace([string]$Secrets.webhook.authHeader)) {
        $headers['Authorization'] = [string]$Secrets.webhook.authHeader
    }

    $payload = [ordered]@{
        title   = $Title
        message = $Message
        content = $Message
        agent   = $AgentId
        urgent  = $Urgent
        time    = [DateTimeOffset]::Now.ToString('o')
    }

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $jsonBody = $payload | ConvertTo-Json -Compress
        $utf8Bytes = [System.Text.Encoding]::UTF8.GetBytes($jsonBody)
        Invoke-RestMethod `
            -Uri ([string]$Secrets.webhook.url) `
            -Method Post `
            -Headers $headers `
            -ContentType 'application/json; charset=utf-8' `
            -Body $utf8Bytes `
            -TimeoutSec $timeoutSec | Out-Null
        return [ordered]@{ Success = $true; Skipped = $false; Provider = 'webhook'; Detail = 'Webhook 推送成功' }
    }
    catch {
        $safeErr = Protect-Text -Value $_.Exception.Message -KnownSecrets $KnownSecrets
        return [ordered]@{ Success = $false; Skipped = $false; Provider = 'webhook'; Detail = $safeErr }
    }
}

function Send-ProviderNotification {
    param(
        [string]$Title,
        [string]$Message,
        [string]$AgentId,
        [bool]$Urgent,
        [System.Collections.IDictionary]$Settings,
        [System.Collections.IDictionary]$Secrets,
        [AllowNull()][string[]]$KnownSecrets
    )

    $active = [string]$Settings.activeProvider
    if ([string]::IsNullOrWhiteSpace($active)) { $active = 'bark' }

    # 若主通道为 Bark 但尚未填 Key，且允许回退旧 Pushover 凭据，则无缝继续使用 Pushover（零中断过渡）
    if ($active -eq 'bark' -and (-not (Test-BarkConfigured -Secrets $Secrets)) -and [bool]$Settings.fallbackToLegacyPushover -and (Test-PushoverConfigured -Secrets $Secrets)) {
        return Send-PushoverNotification -Title $Title -Message $Message -Urgent $Urgent -Settings $Settings -Secrets $Secrets -KnownSecrets $KnownSecrets
    }

    switch ($active) {
        'bark' {
            return Send-BarkNotification -Title $Title -Message $Message -AgentId $AgentId -Urgent $Urgent -Settings $Settings -Secrets $Secrets -KnownSecrets $KnownSecrets
        }
        'pushplus' {
            return Send-PushPlusNotification -Title $Title -Message $Message -Settings $Settings -Secrets $Secrets -KnownSecrets $KnownSecrets
        }
        'ntfy' {
            return Send-NtfyNotification -Title $Title -Message $Message -Urgent $Urgent -Settings $Settings -Secrets $Secrets -KnownSecrets $KnownSecrets
        }
        'pushover' {
            return Send-PushoverNotification -Title $Title -Message $Message -Urgent $Urgent -Settings $Settings -Secrets $Secrets -KnownSecrets $KnownSecrets
        }
        'webhook' {
            return Send-WebhookNotification -Title $Title -Message $Message -AgentId $AgentId -Urgent $Urgent -Settings $Settings -Secrets $Secrets -KnownSecrets $KnownSecrets
        }
        default {
            return [ordered]@{ Success = $false; Skipped = $true; Provider = $active; Detail = "不支持的推送通道：$active" }
        }
    }
}

Export-ModuleMember -Function *
