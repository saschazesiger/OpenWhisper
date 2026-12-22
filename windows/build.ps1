# Builds OpenWhisper.exe.
#
#     powershell -ExecutionPolicy Bypass -File windows\build.ps1         -> dist\OpenWhisper.exe
#     powershell -ExecutionPolicy Bypass -File windows\build.ps1 -Run    ... and starts it
#
# Needs the .NET SDK 10 and nothing else: winget install Microsoft.DotNet.SDK.10
# Started from here, the exe installs itself like a downloaded one.
param(
    [string]$Output,
    # Instead of the one in the file VERSION.
    [string]$Version,
    [switch]$Run
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $Output) { $Output = Join-Path $root 'dist' }
$Output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)

if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    throw 'The .NET SDK is missing. Install it with: winget install Microsoft.DotNet.SDK.10'
}
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
$env:DOTNET_NOLOGO = '1'

$arguments = @('build', (Join-Path $PSScriptRoot 'OpenWhisper.csproj'), '-c', 'Release', '-o', $Output, '-v', 'minimal')
if ($Version) { $arguments += "-p:Version=$Version" }
& dotnet $arguments
if ($LASTEXITCODE -ne 0) { throw "The build failed ($LASTEXITCODE)." }

$exe = Join-Path $Output 'OpenWhisper.exe'
Write-Host "built $exe, version $((Get-Item -LiteralPath $exe).VersionInfo.FileVersion)"
if ($Run) { Start-Process -FilePath $exe }
