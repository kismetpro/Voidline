[CmdletBinding()]
param(
    [string]$SdkRoot = "$env:USERPROFILE\.local\share\android-sdk",
    [string]$LogPath = "$PSScriptRoot\android-sdk-install.log"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
Start-Transcript -LiteralPath $LogPath -Force

$scratch = $null
try {
    # Android SDK repository, cmdline-tools;24.0. SHA-256 from ScoopInstaller/Main
    # bucket/android-clt.json for the same Google archive.
    $archiveUrl = "https://dl.google.com/android/repository/commandlinetools-win-17093898_latest.zip"
    $expectedHash = "38b020bc7228564ced7ca5657410569f2528e1a64d4987d9a3eb5ca19c2fdf4a"
    $scratch = New-Item -ItemType Directory -Path (Join-Path $env:TEMP ([guid]::NewGuid().ToString()))
    $archive = Join-Path $scratch.FullName "commandlinetools.zip"
    $extractRoot = Join-Path $scratch.FullName "extracted"
    $latestRoot = Join-Path $SdkRoot "cmdline-tools\latest"

    Write-Output "Downloading Android command-line tools."
    Invoke-WebRequest -Uri $archiveUrl -OutFile $archive
    $actualHash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualHash -ne $expectedHash) {
        throw "Android command-line tools checksum mismatch: $actualHash"
    }

    Expand-Archive -LiteralPath $archive -DestinationPath $extractRoot
    $properties = Get-Content -LiteralPath (Join-Path $extractRoot "cmdline-tools\source.properties")
    if (-not ($properties -match '^\s*Pkg\.Revision\s*=\s*24\.0(?:\.0)?\s*$')) {
        throw "Expected Android command-line tools 24.0."
    }
    New-Item -ItemType Directory -Force -Path $latestRoot | Out-Null
    Copy-Item -Path (Join-Path $extractRoot "cmdline-tools\*") -Destination $latestRoot -Recurse -Force

    $sdkManager = Join-Path $latestRoot "bin\sdkmanager.bat"
    if (-not (Test-Path -LiteralPath $sdkManager)) {
        throw "sdkmanager was not installed at $sdkManager"
    }

    Write-Output "Accepting Android SDK licenses for the requested build dependencies."
    (1..100 | ForEach-Object { "y" }) | & $sdkManager --sdk_root=$SdkRoot --licenses
    if ($LASTEXITCODE -ne 0) {
        throw "sdkmanager --licenses failed with exit code $LASTEXITCODE"
    }

    Write-Output "Installing pinned Android SDK, Build Tools, CMake, Platform Tools, and NDK."
    & $sdkManager --sdk_root=$SdkRoot `
        "platform-tools" `
        "platforms;android-36" `
        "platforms;android-37.0" `
        "build-tools;37.0.0" `
        "cmake;4.4.5" `
        "ndk;30.0.16248370"
    if ($LASTEXITCODE -ne 0) {
        throw "sdkmanager package install failed with exit code $LASTEXITCODE"
    }

    Write-Output "ANDROID_SDK_READY=$SdkRoot"
} finally {
    if ($null -ne $scratch) {
        Remove-Item -LiteralPath $scratch.FullName -Recurse -Force
    }
    Stop-Transcript
}
