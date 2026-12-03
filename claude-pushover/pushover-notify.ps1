# 兼容入口（薄包装层）：将 Claude Code 系统托管 Hook 转发至新版共享适配器
$adapterPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'adapters\claude-code.ps1'
& $adapterPath
exit $LASTEXITCODE
