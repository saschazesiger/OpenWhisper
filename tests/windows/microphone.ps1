# A virtual microphone for a build machine: whatever is played comes out of
# the microphone. VB-CABLE by VB-Audio, https://vb-audio.com/Cable/
#
# Needs administrator rights and trusts the publisher of the driver, so do not
# run it on a computer you are working on.
#
#     tests/windows/microphone.ps1 -Folder <where the download is kept>
param([Parameter(Mandatory)][string]$Folder)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ($env:CI -ne 'true') { throw 'This installs a driver. Set CI=true if you mean it.' }

function Get-Microphones { @(Get-PnpDevice -Class AudioEndpoint -Status OK -ErrorAction SilentlyContinue | Where-Object FriendlyName -like 'CABLE Output*') }

# A server has its sound switched off.
foreach ($service in 'AudioEndpointBuilder', 'audiosrv') {
    Set-Service $service -StartupType Automatic
    Start-Service $service
}
# And its privacy settings may keep desktop apps from the microphone.
foreach ($hive in 'HKLM:', 'HKCU:') {
    foreach ($key in 'microphone', 'microphone\NonPackaged') {
        $path = "$hive\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\$key"
        try {
            if (-not (Test-Path $path)) { New-Item $path -Force | Out-Null }
            Set-ItemProperty $path -Name Value -Value Allow
        }
        catch { Write-Host "${path}: $($_.Exception.Message)" }
    }
}

New-Item -ItemType Directory -Force $Folder | Out-Null
$zip = Join-Path $Folder 'vbcable.zip'
if (-not (Test-Path $zip)) {
    foreach ($pack in 45, 43) {
        try {
            Invoke-WebRequest "https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack$pack.zip" -OutFile $zip -MaximumRetryCount 3 -RetryIntervalSec 5
            Write-Host "VB-CABLE, pack $pack"
            break
        }
        catch {
            Write-Host "pack ${pack}: $($_.Exception.Message)"
            Remove-Item $zip -ErrorAction SilentlyContinue
        }
    }
}
if (-not (Test-Path $zip)) { throw 'VB-CABLE could not be downloaded.' }
Write-Host "sha256 $((Get-FileHash $zip -Algorithm SHA256).Hash)"

$driver = Join-Path $env:RUNNER_TEMP 'vbcable'
Expand-Archive $zip $driver -Force

# Windows asks before it installs a driver, unless the publisher is trusted.
$store = [Security.Cryptography.X509Certificates.X509Store]::new('TrustedPublisher', 'LocalMachine')
$store.Open('ReadWrite')
Get-ChildItem $driver -Recurse -Include *.sys, *.cat, *.exe |
    ForEach-Object { (Get-AuthenticodeSignature $_.FullName).SignerCertificate } |
    Where-Object { $_ } | Sort-Object Thumbprint -Unique |
    ForEach-Object { Write-Host "trusted: $($_.Subject)"; $store.Add($_) }
$store.Close()

# Once and no more: a second run takes the driver away again.
$setup = Start-Process (Join-Path $driver 'VBCABLE_Setup_x64.exe') -ArgumentList '-i', '-h' -WorkingDirectory $driver -PassThru
if (-not $setup.WaitForExit(120000)) { Write-Host 'The setup is still open. The driver may be there anyway.' }

for ($attempt = 0; $attempt -lt 60 -and -not (Get-Microphones); $attempt++) {
    # The sound service sometimes notices a new device only when it starts.
    if ($attempt -eq 20) { Restart-Service audiosrv -Force }
    Start-Sleep -Milliseconds 500
}
Get-PnpDevice -Class AudioEndpoint, MEDIA -ErrorAction SilentlyContinue | Format-Table Status, Class, FriendlyName -AutoSize | Out-String | Write-Host
if (-not (Get-Microphones)) {
    Get-Content "$env:windir\INF\setupapi.dev.log" -Tail 60 -ErrorAction SilentlyContinue | Write-Host
    throw 'The virtual microphone did not appear.'
}
if (-not $setup.HasExited) { $setup.Kill() }
