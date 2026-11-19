$zipPath = "$env:USERPROFILE\Downloads\flutter_windows_3.44.2-stable.zip"
$extractRoot = "$env:USERPROFILE\flutter_sdk"
$flutterDir = Join-Path $extractRoot 'flutter'
$targetDevice = 'R3CY10JHXFD'
$pollSeconds = 300

Write-Host "Polling every $pollSeconds seconds for download process matching $zipPath"

while ($true) {
    $curlProcs = Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -and $_.CommandLine -match [regex]::Escape($zipPath) }
    if (-not $curlProcs) {
        Write-Host "$(Get-Date -Format o) | No download process found. Assuming download is finished."
        break
    }
    Write-Host "$(Get-Date -Format o) | Download still running. PID(s): $($curlProcs.ProcessId -join ', ')"
    Start-Sleep -Seconds $pollSeconds
}

if (-not (Test-Path $zipPath)) {
    throw "Download ended but zip file is missing: $zipPath"
}

Write-Host "Download completed. Extracting SDK..."
if (Test-Path $extractRoot) {
    Remove-Item -Recurse -Force -Path $extractRoot
}
Expand-Archive -Path $zipPath -DestinationPath $extractRoot -Force

$flutter = Join-Path $flutterDir 'bin\flutter.bat'
if (-not (Test-Path $flutter)) {
    throw "Flutter executable not found after extraction: $flutter"
}

Write-Host "Using Flutter SDK at $flutter"
& $flutter doctor -v
& $flutter devices
& $flutter build apk --release
& $flutter install --device-id $targetDevice
Write-Host "Build and install finished."
