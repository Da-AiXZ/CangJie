# 一键打包仓颉 arm64 精简 Release APK（自动 repack cangjie-backends.cjbin + 断言 + subst W: 规避中文路径）
param(
    [switch]$SkipPack
)

$ErrorActionPreference = "Stop"
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
Push-Location $RepoRoot
try {
    if (Test-Path ".\env.ps1") {
        . .\env.ps1
    }

    if (-not $SkipPack) {
        Write-Host "[1/3] Packing cangjie-backends.cjbin..." -ForegroundColor Cyan
        python runtime-proot/scripts/pack_backends.py
        if ($LASTEXITCODE -ne 0) { throw "pack_backends.py failed ($LASTEXITCODE)" }
    }

    Write-Host "[2/3] Mounting subst W: -> $RepoRoot" -ForegroundColor Cyan
    if (Test-Path "W:\") { subst W: /d | Out-Null }
    subst W: "$RepoRoot"
    try {
        $staleKotlin = "W:\app\build\app\intermediates\kotlin\compileReleaseKotlin"
        if (Test-Path $staleKotlin) {
            Remove-Item -Recurse -Force $staleKotlin
        }
        Write-Host "[3/3] Building slim arm64 Release APK..." -ForegroundColor Cyan
        & "W:\app\android\gradlew.bat" -p "W:\app\android" assembleRelease --no-daemon `
            "-Pkotlin.incremental=false" `
            "-Ptarget-platform=android-arm64" `
            "-Ptarget=lib/main.dart" `
            "-Ptree-shake-icons=true" `
            -x lintVitalRelease -x lintVitalAnalyzeRelease -x lintVitalReportRelease
        if ($LASTEXITCODE -ne 0) { throw "Gradle assembleRelease failed ($LASTEXITCODE)" }
    } finally {
        subst W: /d | Out-Null
    }

    $apk = Join-Path $RepoRoot "app\build\app\outputs\flutter-apk\app-release.apk"
    if (Test-Path $apk) {
        $mb = [math]::Round((Get-Item $apk).Length / 1MB, 2)
        Write-Host "OK: $apk ($mb MB)" -ForegroundColor Green
    } else {
        throw "APK not found: $apk"
    }
} finally {
    Pop-Location
}
