# Fetches iDvel/rime-ice dictionaries & base schemas into output/data during build
# while preserving Weasel AI Edition's custom schemas, Lua processors, and weasel.yaml.
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$DataDir = Join-Path $Root "output\data"
$7z = Join-Path $Root "output\7z.exe"
$Curl = Join-Path $Root "output\curl.exe"

New-Item -ItemType Directory -Force -Path $DataDir | Out-Null

if (-not (Test-Path (Join-Path $DataDir "rime_ice.schema.yaml"))) {
    Write-Host "==> Fetching iDvel/rime-ice for bundled Weasel AI Edition..."
    $TmpZip = Join-Path $env:TEMP "weasel-rime-ice.zip"
    $TmpExt = Join-Path $env:TEMP "weasel-rime-ice-ext"
    if (Test-Path $TmpZip) { Remove-Item $TmpZip -Force }
    if (Test-Path $TmpExt) { Remove-Item $TmpExt -Recurse -Force }

    if (Test-Path $Curl) {
        & $Curl -L --fail --retry 3 -o $TmpZip "https://github.com/iDvel/rime-ice/archive/refs/heads/main.zip"
        if ($LASTEXITCODE -ne 0) { throw "Failed to download rime-ice" }
    } else {
        Invoke-WebRequest -Uri "https://github.com/iDvel/rime-ice/archive/refs/heads/main.zip" -OutFile $TmpZip -UseBasicParsing
    }

    if (Test-Path $7z) {
        & $7z x $TmpZip "-o$TmpExt" -y | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Failed to extract rime-ice" }
    } else {
        Expand-Archive -Path $TmpZip -DestinationPath $TmpExt -Force
    }

    $Src = Join-Path $TmpExt "rime-ice-main"
    # Copy top-level rime-ice schema/dict files and rime.lua without clobbering default.custom.yaml / weasel.yaml
    foreach ($item in (Get-ChildItem -Path $Src)) {
        if ($item.Name -in @(".github", ".gitignore", "LICENSE", "README.md", "others", "default.yaml")) {
            continue
        }
        $dst = Join-Path $DataDir $item.Name
        if ($item.PSIsContainer) {
            New-Item -ItemType Directory -Force -Path $dst | Out-Null
            Copy-Item -Path (Join-Path $item.FullName "*") -Destination $dst -Recurse -Force
        } else {
            if (-not (Test-Path $dst)) {
                Copy-Item -Path $item.FullName -Destination $dst -Force
            }
        }
    }

    Remove-Item $TmpZip -Force -ErrorAction SilentlyContinue
    Remove-Item $TmpExt -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "==> Bundled rime-ice dictionaries and schemas into output\data."
}

# Ensure default.yaml prioritizes rime_ice_fluency & rime_ice out-of-the-box even when default.custom.yaml is empty
$DefaultYaml = Join-Path $DataDir "default.yaml"
if (Test-Path $DefaultYaml) {
    $rawDef = Get-Content -Path $DefaultYaml -Raw -Encoding UTF8
    if ($rawDef -notmatch "rime_ice_fluency") {
        $rawDef = $rawDef -replace "(?m)^schema_list:\r?\n(?:\s+-\s+schema:.*\r?\n)+", "schema_list:`r`n  - schema: rime_ice`r`n  - schema: rime_ice_fluency`r`n  - schema: luna_pinyin`r`n"
        $rawDef = $rawDef -replace "Shift_L:\s*inline_ascii", "Shift_L: commit_code"
        $rawDef = $rawDef -replace "Shift_R:\s*commit_text", "Shift_R: noop"
        Set-Content -Path $DefaultYaml -Value $rawDef -Encoding UTF8
        Write-Host "==> Updated output\data\default.yaml default schema_list to rime_ice_fluency."
    }
}

