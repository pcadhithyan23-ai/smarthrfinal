$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
$key = (Read-Host "Paste Supabase publishable key (sb_publishable_...)").Trim()
if (-not $key.StartsWith("sb_publishable_")) { throw "Use the publishable key only, never a secret or service_role key." }
& "C:\src\flutter\bin\flutter.bat" pub get
if ($LASTEXITCODE -ne 0) { throw "pub get failed" }
& "C:\src\flutter\bin\flutter.bat" build apk --release --target-platform android-arm64 --split-per-abi --dart-define=SUPABASE_URL=https://bzecekivnmdqdajrgvdk.supabase.co "--dart-define=SUPABASE_PUBLISHABLE_KEY=$key"
if ($LASTEXITCODE -ne 0) { throw "APK build failed" }
Write-Host "APK: build/app/outputs/flutter-apk/app-arm64-v8a-release.apk"

