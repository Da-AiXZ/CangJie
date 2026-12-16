# F-drive unified toolchain & cache configuration for 仓颉 (Cangjie)
$env:FLUTTER_HOME = 'F:\toolchain\flutter'
$env:JAVA_HOME = 'F:\toolchain\jdk\jdk-17.0.21.1+2'
$env:ANDROID_HOME = 'F:\toolchain\android-sdk'
$env:ANDROID_SDK_ROOT = 'F:\toolchain\android-sdk'
$env:ANDROID_USER_HOME = 'F:\toolchain\.android'
$env:GRADLE_USER_HOME = 'F:\toolchain\gradle-home'
$env:PUB_CACHE = 'F:\toolchain\pub-cache'
$env:npm_config_cache = 'F:\DevTools\npm-cache'
$env:npm_config_prefix = 'F:\DevTools\npm-global'
$env:pnpm_config_store_dir = 'F:\DevTools\pnpm-store'
$env:pnpm_config_cache_dir = 'F:\DevTools\pnpm-cache'
$env:pnpm_config_state_dir = 'F:\DevTools\pnpm-state'
$env:pnpm_config_engine_strict = 'false'
$env:PIP_CACHE_DIR = 'F:\toolchain\pip-cache'

$paths = @(
    'F:\toolchain\flutter\bin',
    'F:\toolchain\jdk\jdk-17.0.21.1+2\bin',
    'F:\toolchain\android-sdk\platform-tools',
    'F:\toolchain\android-sdk\cmdline-tools\latest\bin',
    'F:\DevTools\nodejs\current',
    'F:\DevTools\npm-global',
    'F:\DevTools\Python310',
    'F:\DevTools\Python310\Scripts',
    'F:\Git\cmd'
)
$env:PATH = ($paths -join ';') + ';' + $env:PATH

$proxyReg = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
if ($proxyReg -and $proxyReg.ProxyEnable -eq 1 -and $proxyReg.ProxyServer) {
    $proxyUrl = $proxyReg.ProxyServer
    if ($proxyUrl -notmatch '^https?://') { $proxyUrl = "http://$proxyUrl" }
    $env:HTTP_PROXY = $proxyUrl
    $env:HTTPS_PROXY = $proxyUrl
    $env:ALL_PROXY = $proxyUrl
    $env:NO_PROXY = '127.0.0.1,localhost'
    if ($proxyUrl -match '^https?://([^:]+):(\d+)') {
        $pHost = $Matches[1]
        $pPort = $Matches[2]
        $env:JAVA_TOOL_OPTIONS = "-Dhttp.proxyHost=$pHost -Dhttp.proxyPort=$pPort -Dhttps.proxyHost=$pHost -Dhttps.proxyPort=$pPort"
    }
}

