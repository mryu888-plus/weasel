@echo off
setlocal
cd /d "%~dp0"

set "PY="
for /f "delims=" %%I in ('where python.exe 2^>nul') do (
    echo "%%I" | findstr /i "WindowsApps" >nul || (if not defined PY set "PY=%%I")
)
if not defined PY (
    for /d %%D in ("%LOCALAPPDATA%\Programs\Python\Python3*" "C:\Python3*") do (
        if exist "%%~fD\python.exe" set "PY=%%~fD\python.exe"
    )
)
if not defined PY (
    where py.exe >nul 2>&1 && set "PY=py.exe"
)
if not defined PY (
    echo [ERROR] python.exe not found. Please install Python 3.10+.
    exit /b 1
)

if not exist ".venv\Scripts\python.exe" (
    echo [1/3] Creating isolated Python venv for SFT training...
    "%PY%" -m venv ".venv"
    if errorlevel 1 exit /b 1
    echo [2/3] Installing PyTorch CUDA + PEFT + TRL + GGUF dependencies...
    ".venv\Scripts\python.exe" -m pip install --upgrade pip
    ".venv\Scripts\pip.exe" install torch --index-url https://download.pytorch.org/whl/cu124
    ".venv\Scripts\pip.exe" install "transformers>=4.51.0" peft trl datasets accelerate sentencepiece protobuf gguf
)

echo [3/3] Building personal IME dataset and running LoRA SFT + GGUF Q4_K_M export...
".venv\Scripts\python.exe" "%~dp0train_sft.py" %*
if "%~1"=="" pause
