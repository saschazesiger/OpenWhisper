# Asks Microsoft Defender about a file. Fails only when Defender finds
# something: a build machine on which it is switched off proves nothing.
#
#     tests/windows/defender.ps1 -File OpenWhisper.exe
param([Parameter(Mandatory)][string]$File)

$File = (Resolve-Path $File -ErrorAction Stop).Path
$tool = @(Get-ChildItem "$env:ProgramData\Microsoft\Windows Defender\Platform\*\MpCmdRun.exe" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending) +
    @(Get-Item "$env:ProgramFiles\Windows Defender\MpCmdRun.exe" -ErrorAction SilentlyContinue) | Select-Object -First 1
if (-not $tool) { Write-Host '::notice::Microsoft Defender is not on this machine.'; exit 0 }

Start-Service WinDefend -ErrorAction SilentlyContinue
& $tool.FullName -SignatureUpdate | Write-Host
Get-MpComputerStatus -ErrorAction SilentlyContinue | Format-List AMServiceEnabled, AntivirusEnabled, AntivirusSignatureVersion, AntivirusSignatureLastUpdated | Out-String | Write-Host

# Without remedy: only the answer is of interest, and the file is needed.
$answer = & $tool.FullName -Scan -ScanType 3 -File $File -DisableRemediation | Out-String
$code = $LASTEXITCODE
Write-Host $answer
if ($answer -match 'found\s+[1-9]\d*\s+threat|LIST OF DETECTED THREATS') {
    Write-Host '::error::Microsoft Defender takes the exe for a threat.'
    exit 1
}
if ($code -ne 0) { Write-Host "::notice::Microsoft Defender could not scan the exe ($code)." }
exit 0
