param(
    [string]$Name = "",
    [int]$Port = 47821,
    [string]$HerdrPath = "",
    [string]$VncPassword = ""
)

$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent $PSScriptRoot
$Cli = Join-Path $RepoRoot "host\bin\pocketcrew-host.mjs"

if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    Write-Error "未检测到 Node.js (>= 20)。请先运行: winget install OpenJS.NodeJS.LTS"
    exit 1
}

$initArgs = @($Cli, "init", "--port", "$Port")
if ($Name) { $initArgs += @("--name", $Name) }
if ($HerdrPath) { $initArgs += @("--herdr", $HerdrPath) }
if ($VncPassword) { $initArgs += @("--vnc-password", $VncPassword) }

Write-Host "==> 初始化 PocketCrew Windows 后台伴侣..." -ForegroundColor Cyan
& node @initArgs

Write-Host "==> 注册并启动 Windows 登录自启后台任务..." -ForegroundColor Cyan
& node $Cli install-service

Write-Host "==> 运行环境自检..." -ForegroundColor Cyan
& node $Cli doctor

Write-Host ""
Write-Host "==> 生成手机一键配对二维码（打开 iPhone PocketCrew 扫码即可）:" -ForegroundColor Green
& node $Cli pair
