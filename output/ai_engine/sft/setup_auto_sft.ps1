# Registers or updates a weekly background scheduled task (RimePersonalSFT)
# that runs personal LoRA SFT only when new samples >= 40 and NVIDIA GPU is idle.
param(
    [string]$TaskName = "RimePersonalSFT",
    [ValidateSet("Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday")]
    [string]$DayOfWeek = "Sunday",
    [string]$Time = "13:00",
    [int]$MinNewSamples = 40
)

$ErrorActionPreference = "Stop"
$SftDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RunBat = Join-Path $SftDir "run_sft.bat"

if (-not (Test-Path $RunBat)) {
    throw "Cannot find run_sft.bat at $RunBat"
}

$Action = New-ScheduledTaskAction `
    -Execute "powershell.exe" `
    -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command `"& '$RunBat' --auto --min-new-samples $MinNewSamples`"" `
    -WorkingDirectory $SftDir

$Trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $DayOfWeek -At $Time
$Settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -MultipleInstances IgnoreNew

Register-ScheduledTask `
    -TaskName $TaskName `
    -Action $Action `
    -Trigger $Trigger `
    -Settings $Settings `
    -Description "Rime-AI-Fluency periodic idle-GPU personal LoRA SFT" `
    -Force | Out-Null

Write-Host "[OK] Scheduled task '$TaskName' registered ($DayOfWeek at $Time, --auto --min-new-samples $MinNewSamples)." -ForegroundColor Green
