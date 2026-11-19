$zip = "$env:USERPROFILE\Downloads\OpenJDK17.zip"
$outDir = "$env:USERPROFILE\jdk-17"
$downloadUrl = 'https://github.com/adoptium/temurin17-binaries/releases/latest/download/OpenJDK17U-jdk_x64_windows_hotspot.zip'

if (-not (Test-Path $zip)) {
    Write-Host "Downloading Temurin JDK 17..."
    curl.exe -L -o $zip $downloadUrl
}

if (Test-Path $outDir) { Remove-Item -Recurse -Force $outDir }

Write-Host "Extracting JDK to temporary folder..."
$temp = "$env:USERPROFILE\jdk17_temp"
if (Test-Path $temp) { Remove-Item -Recurse -Force $temp }
New-Item -ItemType Directory -Path $temp | Out-Null
Expand-Archive -Path $zip -DestinationPath $temp -Force

# Find the extracted jdk folder
$jdkFolder = Get-ChildItem $temp -Directory | Where-Object { $_.Name -match '^jdk' -or $_.Name -match 'Temurin' } | Select-Object -First 1
if (-not $jdkFolder) { Write-Error "Could not find extracted JDK folder in $temp"; exit 1 }

Write-Host "Renaming $($jdkFolder.FullName) -> $outDir"
Rename-Item $jdkFolder.FullName $outDir -Force

# Clean temp
Remove-Item -Recurse -Force $temp

# Set JAVA_HOME and update user PATH
$jdkBin = Join-Path $outDir 'bin'
setx JAVA_HOME $outDir | Out-Null
$uPath = [Environment]::GetEnvironmentVariable('Path','User')
if ($uPath -notmatch [regex]::Escape($jdkBin)) {
    [Environment]::SetEnvironmentVariable('Path', $jdkBin + ';' + $uPath, 'User')
}
# Set for current session
$env:JAVA_HOME = $outDir
$env:PATH = $jdkBin + ';' + $env:PATH

Write-Host 'Java installed at' $outDir
java -version 2>&1 | ForEach-Object { Write-Host $_ }

# Retry flutter build/install using local flutter
$flutter = 'C:\Users\tsuom\flutter_sdk\flutter\bin\flutter.bat'
if (-not (Test-Path $flutter)) { Write-Error 'Flutter binary not found'; exit 1 }

Write-Host 'Running flutter build apk --release'
& $flutter build apk --release
Write-Host 'Attempting to install APK to device R3CY10JHXFD'
& $flutter install --device-id R3CY10JHXFD
Write-Host 'Done'"}``json