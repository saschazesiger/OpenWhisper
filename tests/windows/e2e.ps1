# Dictates with the finished exe: a computer voice into a virtual microphone,
# a stand-in for Gemini, and at the end a text field that has to contain the
# sentence.
#
# Made for the build machines of GitHub, after tests/windows/microphone.ps1.
# It presses keys and moves the mouse, so do not run it on a computer you are
# working on.
#
#     tests/windows/e2e.ps1 -App OpenWhisper.exe -Out <folder> -Way direct|litellm
param(
    [Parameter(Mandatory)][string]$App,
    [Parameter(Mandatory)][string]$Out,
    [Parameter(Mandatory)][ValidateSet('direct', 'litellm')][string]$Way
)

$ErrorActionPreference = 'Stop'
$App = (Resolve-Path $App).Path
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path
Set-Location (Join-Path $PSScriptRoot '../..')
$tester = Join-Path $env:RUNNER_TEMP 'tester'

if (-not (Test-Path "$tester/E2E.exe")) {
    dotnet build windows/Tests/E2E/E2E.csproj -c Release -o $tester -v quiet
    if ($LASTEXITCODE -ne 0) { throw 'The tester did not compile.' }
}

# The machine's own console windows are not part of the test.
(New-Object -ComObject Shell.Application).MinimizeAll()
Start-Sleep 1

$started = Get-Date
& "$tester/E2E.exe" --app $App --out $Out --way $Way
$result = $LASTEXITCODE

foreach ($log in "$Out/data/OpenWhisper.log", "$env:LOCALAPPDATA/OpenWhisper/OpenWhisper.log") {
    if (-not (Test-Path $log)) { continue }
    Write-Host "`n--- the app"
    Get-Content $log -Encoding utf8 | Write-Host
    if ($log -notlike "$Out*") { Move-Item $log "$Out/OpenWhisper.log" -Force }
}
if ($result -ne 0) {
    foreach ($log in 'gemini.log', 'litellm.log') {
        if (Test-Path "$Out/$log") { Write-Host "`n--- $log"; Get-Content "$Out/$log" -Encoding utf8 -Tail 40 | Write-Host }
    }
    # An app that crashes tells Windows why.
    Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = '.NET Runtime', 'Application Error'; StartTime = $started } -ErrorAction SilentlyContinue |
        ForEach-Object { Write-Host "`n--- $($_.ProviderName)"; Write-Host $_.Message }
}
exit $result
