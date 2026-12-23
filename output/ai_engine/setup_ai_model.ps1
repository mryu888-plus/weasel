<#
.SYNOPSIS
    One-click Local AI Model & Wanxiang Grammar Downloader for Weasel AI Edition.
    Invoked directly from the Weasel tray menu: "AI 助手 -> 下载本地 AI 模型".
#>
param(
    [switch]$SkipGrammar
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$WeaselRoot = Split-Path -Parent $ScriptDir

$RimeUserDir = ""
if (Test-Path "HKCU:\Software\Rime\Weasel") {
    $prop = Get-ItemProperty -Path "HKCU:\Software\Rime\Weasel" -ErrorAction SilentlyContinue
    if ($prop -and $prop.RimeUserDir) { $RimeUserDir = $prop.RimeUserDir }
}
if (-not $RimeUserDir) { $RimeUserDir = Join-Path $env:APPDATA "Rime" }

$UserAiDir = Join-Path $RimeUserDir "ai_engine"
$LlamaDir  = Join-Path $UserAiDir "llama"
$ModelsDir = Join-Path $UserAiDir "models"
New-Item -ItemType Directory -Force -Path $LlamaDir, $ModelsDir | Out-Null

$CurlExe = Join-Path $WeaselRoot "curl.exe"
$7zExe   = Join-Path $WeaselRoot "7z.exe"
$DeployerExe = Join-Path $WeaselRoot "WeaselDeployer.exe"

function Invoke-FastDownload([string]$Url, [string]$Dest) {
    if (Test-Path $CurlExe) {
        & $CurlExe -L --fail --retry 3 -C - -o $Dest $Url
        if ($LASTEXITCODE -ne 0) { throw "Download failed: $Url" }
    } elseif (Get-Command curl.exe -ErrorAction SilentlyContinue) {
        & curl.exe -L --fail --retry 3 -C - -o $Dest $Url
        if ($LASTEXITCODE -ne 0) { throw "Download failed: $Url" }
    } else {
        Invoke-WebRequest -Uri $Url -OutFile $Dest -UseBasicParsing
    }
}

function Expand-Fast([string]$ZipPath, [string]$DestDir) {
    if (Test-Path $7zExe) {
        & $7zExe x $ZipPath "-o$DestDir" -y | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "7z extraction failed: $ZipPath" }
    } else {
        Expand-Archive -Path $ZipPath -DestinationPath $DestDir -Force
    }
}

Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host "  小狼毫原生 AI 引擎 · 本地模型与万象语法一键安装器" -ForegroundColor Cyan
Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host "目标目录: $UserAiDir`n"

# 1. llama.cpp runtime (CUDA 12.4 for NVIDIA, Vulkan for AMD/Intel)
$ExistingLlama = Get-ChildItem -Path $LlamaDir -Filter "llama-server.exe" -Recurse -ErrorAction SilentlyContinue
if (-not $ExistingLlama) {
    Write-Host "[1/3] 正在检测显卡并下载 llama.cpp 推理运行时..." -ForegroundColor Yellow
    $HasNvidia = $null -ne (Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue)
    $Rel = Invoke-RestMethod -Uri "https://api.github.com/repos/ggml-org/llama.cpp/releases/latest" -Headers @{ "User-Agent" = "Weasel-AI" }
    if ($HasNvidia) {
        $MainAsset = $Rel.assets | Where-Object { $_.name -like "llama-*-bin-win-cuda-12.*-x64.zip" } | Select-Object -First 1
        $RtAsset   = $Rel.assets | Where-Object { $_.name -like "cudart-llama-bin-win-cuda-12.*-x64.zip" } | Select-Object -First 1
        Write-Host "  -> 检测到 NVIDIA 显卡，选用 CUDA 后端: $($MainAsset.name)" -ForegroundColor Green
    } else {
        $MainAsset = $Rel.assets | Where-Object { $_.name -like "llama-*-bin-win-vulkan-x64.zip" } | Select-Object -First 1
        $RtAsset   = $null
        Write-Host "  -> 选用通用 Vulkan 显卡加速后端: $($MainAsset.name)" -ForegroundColor Green
    }
    $TmpZip = Join-Path $env:TEMP $MainAsset.name
    Invoke-FastDownload $MainAsset.browser_download_url $TmpZip
    Expand-Fast $TmpZip $LlamaDir
    Remove-Item $TmpZip -Force -ErrorAction SilentlyContinue

    if ($RtAsset) {
        $RtZip = Join-Path $env:TEMP $RtAsset.name
        Invoke-FastDownload $RtAsset.browser_download_url $RtZip
        Expand-Fast $RtZip $LlamaDir
        Remove-Item $RtZip -Force -ErrorAction SilentlyContinue
    }
} else {
    Write-Host "[1/3] llama-server.exe 已就绪，跳过下载。" -ForegroundColor Green
}

# 2. Qwen3.5-0.8B-Q4_K_M.gguf (~508 MB)
$ModelDest = Join-Path $ModelsDir "Qwen3.5-0.8B-Q4_K_M.gguf"
if (-not (Test-Path $ModelDest)) {
    Write-Host "`n[2/3] 正在下载本地大模型 Qwen3.5-0.8B-Q4_K_M.gguf (~508 MB)..." -ForegroundColor Yellow
    $HfBase = if ($env:HF_ENDPOINT) { $env:HF_ENDPOINT.TrimEnd('/') } else { "https://huggingface.co" }
    $ModelUrl = "$HfBase/unsloth/Qwen3.5-0.8B-GGUF/resolve/main/Qwen3.5-0.8B-Q4_K_M.gguf"
    try {
        Invoke-FastDownload $ModelUrl $ModelDest
    } catch {
        Write-Host "  -> HuggingFace 直连较慢，自动切换 hf-mirror.com 镜像重试..." -ForegroundColor DarkYellow
        Invoke-FastDownload "https://hf-mirror.com/unsloth/Qwen3.5-0.8B-GGUF/resolve/main/Qwen3.5-0.8B-Q4_K_M.gguf" $ModelDest
    }
} else {
    Write-Host "`n[2/3] Qwen3.5-0.8B-Q4_K_M.gguf 已存在，跳过下载。" -ForegroundColor Green
}

# 3. Wanxiang LTS N-gram grammar (~366 MB)
$GramDest = Join-Path $RimeUserDir "wanxiang-lts-zh-hans.gram"
if (-not $SkipGrammar -and -not (Test-Path $GramDest)) {
    Write-Host "`n[3/3] 正在下载万象中文语法模型 wanxiang-lts-zh-hans.gram (~366 MB，日常 0 显存整句消歧)..." -ForegroundColor Yellow
    Invoke-FastDownload "https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram" $GramDest
    if (Test-Path $DeployerExe) {
        Write-Host "  -> 正在触发小狼毫重新部署以激活万象语法模型..."
        Start-Process -FilePath $DeployerExe -ArgumentList "/deploy" -Wait
    }
} else {
    Write-Host "`n[3/3] 万象中文语法模型已就绪。" -ForegroundColor Green
}

Write-Host "`n[完成] 本地 AI 模型已全部就绪！现在输入任意长句拼音后连敲两下单引号 '' 即可体验（闲置 180 秒自动释放回 0 显存）。" -ForegroundColor Green
Write-Host "按任意键关闭窗口..."
$null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
