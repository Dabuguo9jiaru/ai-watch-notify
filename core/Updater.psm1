# AI Watch Notify - 自动版本检测与安全同步更新模块（兼容 Windows PowerShell 5.1）
Set-StrictMode -Version Latest

$Script:RepoOwner = 'Dabuguo9jiaru'
$Script:RepoName = 'ai-watch-notify'
$Script:CacheTtlHours = 24

function Get-LocalAppVersion {
    $root = Get-WorkspaceRoot
    $verPath = Join-Path $root 'VERSION'
    if (Test-Path -LiteralPath $verPath -PathType Leaf) {
        $v = (Get-Content -LiteralPath $verPath -Raw -Encoding UTF8).Trim()
        if (-not [string]::IsNullOrWhiteSpace($v)) { return ($v -replace '^[vV]', '') }
    }
    return '2.0.0'
}

function Compare-SemVer {
    param(
        [string]$VersionA,
        [string]$VersionB
    )

    $cleanA = ($VersionA -replace '^[vV]', '') -replace '[-+].*$', ''
    $cleanB = ($VersionB -replace '^[vV]', '') -replace '[-+].*$', ''
    try {
        $va = [System.Version]$cleanA
        $vb = [System.Version]$cleanB
        return $va.CompareTo($vb)
    }
    catch {
        return [string]::Compare($cleanA, $cleanB, $true)
    }
}

function Get-UpdateCachePath {
    return Join-Path (Get-WorkspaceRoot) 'state\.update-cache.json'
}

function Check-AppUpdate {
    param([switch]$Force)

    $localVer = Get-LocalAppVersion
    $result = [ordered]@{
        LocalVersion  = $localVer
        LatestVersion = $localVer
        HasUpdate     = $false
        ReleaseUrl    = "https://github.com/$($Script:RepoOwner)/$($Script:RepoName)/releases"
        ZipballUrl    = ''
        ReleaseNotes  = ''
        FromCache     = $false
        Error         = ''
    }

    $cachePath = Get-UpdateCachePath
    if (-not $Force -and (Test-Path -LiteralPath $cachePath -PathType Leaf)) {
        try {
            $cached = (Get-Content -LiteralPath $cachePath -Raw -Encoding UTF8) | ConvertFrom-Json
            $checkedAt = [DateTimeOffset]::Parse([string]$cached.checked_at)
            if (([DateTimeOffset]::Now - $checkedAt).TotalHours -lt $Script:CacheTtlHours) {
                $result.LatestVersion = [string]$cached.latest_version
                $result.ReleaseUrl = [string]$cached.release_url
                $result.ZipballUrl = [string]$cached.zipball_url
                $result.ReleaseNotes = [string]$cached.release_notes
                $result.HasUpdate = ((Compare-SemVer -VersionA $result.LatestVersion -VersionB $localVer) -gt 0)
                $result.FromCache = $true
                return $result
            }
        }
        catch {}
    }

    $apiUrl = "https://api.github.com/repos/$($Script:RepoOwner)/$($Script:RepoName)/releases/latest"
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $headers = @{ 'User-Agent' = 'ai-watch-notify-updater'; 'Accept' = 'application/vnd.github+json' }
        $timeout = if ($Force) { 8 } else { 3 }
        $resp = Invoke-RestMethod -Uri $apiUrl -Headers $headers -TimeoutSec $timeout

        $latest = ([string]$resp.tag_name) -replace '^[vV]', ''
        if (-not [string]::IsNullOrWhiteSpace($latest)) {
            $result.LatestVersion = $latest
            $result.ReleaseUrl = [string]$resp.html_url
            $result.ZipballUrl = [string]$resp.zipball_url
            $notes = [string]$resp.body
            $result.ReleaseNotes = if ($notes.Length -gt 240) { $notes.Substring(0, 239) + '…' } else { $notes }
            $result.HasUpdate = ((Compare-SemVer -VersionA $latest -VersionB $localVer) -gt 0)

            $cacheDir = Split-Path -Parent $cachePath
            if (-not (Test-Path -LiteralPath $cacheDir)) {
                New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
            }
            $cacheObj = [ordered]@{
                checked_at     = [DateTimeOffset]::Now.ToString('o')
                latest_version = $result.LatestVersion
                release_url    = $result.ReleaseUrl
                zipball_url    = $result.ZipballUrl
                release_notes  = $result.ReleaseNotes
            }
            $cacheObj | ConvertTo-Json | Set-Content -LiteralPath $cachePath -Encoding UTF8
        }
    }
    catch {
        $result.Error = $_.Exception.Message
    }

    return $result
}

function Invoke-AppUpdate {
    param([switch]$DryRun)

    $root = Get-WorkspaceRoot
    $info = Check-AppUpdate -Force

    if (-not [string]::IsNullOrWhiteSpace($info.Error)) {
        return [ordered]@{ Success = $false; Updated = $false; Message = "检查更新失败（请检查网络）：$($info.Error)" }
    }

    $isGitRepo = (Test-Path -LiteralPath (Join-Path $root '.git') -PathType Container) -and ($null -ne (Get-Command git -ErrorAction SilentlyContinue))

    if ($isGitRepo) {
        Push-Location $root
        try {
            $dirty = @(git status --porcelain 2>$null)
            if ($dirty.Count -gt 0) {
                return [ordered]@{ Success = $false; Updated = $false; Message = '检测到本地有未提交的源码改动，为防止覆盖已取消自动更新；请先提交或暂存后再试。' }
            }

            if ($DryRun) {
                return [ordered]@{ Success = $true; Updated = $false; Message = "Dry-Run 通过：当前 v$($info.LocalVersion)，最新 v$($info.LatestVersion)（Git 模式）" }
            }

            $null = git fetch origin main 2>&1
            $behindCount = [int]((git rev-list --count HEAD..origin/main 2>$null) | Select-Object -First 1)
            if ($behindCount -le 0 -and (-not $info.HasUpdate)) {
                return [ordered]@{ Success = $true; Updated = $false; Message = "当前已是最新版本（v$($info.LocalVersion)），无需更新。" }
            }

            $pullOut = git pull --ff-only origin main 2>&1
            if ($LASTEXITCODE -ne 0) {
                return [ordered]@{ Success = $false; Updated = $false; Message = "git pull 失败：$($pullOut -join ' ')" }
            }

            $newVer = Get-LocalAppVersion
            return [ordered]@{ Success = $true; Updated = $true; Message = "同步更新成功！版本：v$($info.LocalVersion) -> v$newVer（本地凭据与个性化配置均已完整保留）。" }
        }
        finally {
            Pop-Location
        }
    }

    # 非 Git 安装（ZIP 下载用户）：安全下载最新 Release ZIP 覆盖代码文件，严格保留本地凭据/配置/日志/状态
    if (-not $info.HasUpdate) {
        return [ordered]@{ Success = $true; Updated = $false; Message = "当前已是最新版本（v$($info.LocalVersion)），无需更新。" }
    }
    if ([string]::IsNullOrWhiteSpace($info.ZipballUrl)) {
        return [ordered]@{ Success = $false; Updated = $false; Message = "未获取到更新包地址，请手动访问：$($info.ReleaseUrl)" }
    }
    if ($DryRun) {
        return [ordered]@{ Success = $true; Updated = $false; Message = "Dry-Run 通过：将从 $($info.ZipballUrl) 更新至 v$($info.LatestVersion)" }
    }

    $tmpDir = Join-Path $env:TEMP ("ai-watch-update-" + [Guid]::NewGuid().ToString('N'))
    $zipPath = Join-Path $tmpDir 'release.zip'
    try {
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $info.ZipballUrl -Headers @{ 'User-Agent' = 'ai-watch-notify-updater' } -OutFile $zipPath -TimeoutSec 30
        $extractDir = Join-Path $tmpDir 'extracted'
        Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDir -Force
        $innerRoot = Get-ChildItem -LiteralPath $extractDir -Directory | Select-Object -First 1
        if ($null -eq $innerRoot) {
            return [ordered]@{ Success = $false; Updated = $false; Message = '解压更新包失败，请手动下载更新。' }
        }

        $protectedRel = @('config\secrets.json', 'config\settings.json', 'claude-pushover\pushover-config.json')
        $files = Get-ChildItem -LiteralPath $innerRoot.FullName -Recurse -File
        foreach ($f in $files) {
            $rel = $f.FullName.Substring($innerRoot.FullName.Length).TrimStart('\', '/')
            if ($rel -match '^(logs|state|claude-pushover\\logs|claude-pushover\\state|codex-pushover\\logs|codex-pushover\\state)(\\|$)') { continue }
            if ($protectedRel -contains $rel) { continue }

            $dest = Join-Path $root $rel
            $destDir = Split-Path -Parent $dest
            if (-not (Test-Path -LiteralPath $destDir)) {
                New-Item -ItemType Directory -Path $destDir -Force | Out-Null
            }
            Copy-Item -LiteralPath $f.FullName -Destination $dest -Force
        }

        return [ordered]@{ Success = $true; Updated = $true; Message = "ZIP 更新成功！版本：v$($info.LocalVersion) -> v$($info.LatestVersion)（本地凭据与配置已保留）。" }
    }
    catch {
        return [ordered]@{ Success = $false; Updated = $false; Message = "下载或解压更新失败：$($_.Exception.Message)" }
    }
    finally {
        Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Export-ModuleMember -Function *
