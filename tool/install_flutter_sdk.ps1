$zip = "$env:USERPROFILE\Downloads\flutter_windows_3.44.2-stable.zip"
$extractRoot = "$env:USERPROFILE\flutter_sdk"
$flutterDir = Join-Path $extractRoot 'flutter'

if (-not (Test-Path $zip)) {
    Write-Host "Downloading Flutter SDK..."
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $wc = New-Object System.Net.WebClient
    $wc.DownloadFile('https://storage.googleapis.com/flutter_infra_release/releases/stable/windows/flutter_windows_3.44.2-stable.zip', $zip)
}

if (-not (Test-Path "$flutterDir\bin\flutter.bat")) {
    Write-Host "Extracting Flutter SDK to $extractRoot..."
    if (Test-Path $extractRoot) {
        Remove-Item -Recurse -Force -Path $extractRoot
    }
    Expand-Archive -Path $zip -DestinationPath $extractRoot -Force
}

$flutter = Join-Path $flutterDir 'bin\flutter.bat'
if (-not (Test-Path $flutter)) {
    throw "Flutter executable not found at $flutter"
}

Write-Host "Using Flutter SDK at $flutter"
& $flutter doctor -v
& $flutter devices
& $flutter build apk --release
& $flutter install --device-id R3CY10JHXFD
