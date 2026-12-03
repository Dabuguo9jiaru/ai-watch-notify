# 一键注册全局命令 watch-notify 到当前用户的 PowerShell Profile
$ErrorActionPreference = 'Stop'

$RootDir = Split-Path -Parent $PSScriptRoot
$EntryScript = Join-Path $RootDir 'watch-notify.ps1'

$profileTargets = @($PROFILE)
$ps7Profile = Join-Path $env:USERPROFILE 'Documents\PowerShell\Microsoft.PowerShell_profile.ps1'
if ($profileTargets -notcontains $ps7Profile -and (Test-Path -LiteralPath (Split-Path -Parent $ps7Profile))) {
    $profileTargets += $ps7Profile
}

$block = @"
# >>> ai-watch-notify shortcut start
function watch-notify {
    & "$EntryScript" @args
}
# <<< ai-watch-notify shortcut end
"@

$markerPattern = '(?s)# >>> ai-watch-notify shortcut start.*?# <<< ai-watch-notify shortcut end\r?\n?'
$utf8Bom = New-Object System.Text.UTF8Encoding($true)

foreach ($target in $profileTargets) {
    $dir = Split-Path -Parent $target
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $existing = if (Test-Path -LiteralPath $target -PathType Leaf) {
        [System.IO.File]::ReadAllText($target, [System.Text.Encoding]::UTF8)
    }
    else { '' }

    if ($existing -match $markerPattern) {
        $updated = [regex]::Replace($existing, $markerPattern, $block + "`n")
    }
    else {
        $updated = ($existing.TrimEnd() + "`n`n" + $block + "`n").TrimStart()
    }

    [System.IO.File]::WriteAllText($target, $updated, $utf8Bom)
    Write-Host "[OK] 已写入全局命令 watch-notify -> $target" -ForegroundColor Green
}

Write-Host '新开 PowerShell 窗口（或执行 . $PROFILE）后，在任意目录输入 watch-notify 即可打开控制台。' -ForegroundColor Cyan
