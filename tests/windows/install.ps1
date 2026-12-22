# Installs the finished exe the way people do: from the Downloads folder, with
# install.ps1 over a copy that is running, and once more with a newer version.
# Then uninstalls it. Made for the build machines of GitHub.
#
#     tests/windows/install.ps1 -App OpenWhisper.exe -Newer <the same with a higher version> -Out <folder for pictures>
param(
    [Parameter(Mandatory)][string]$App,
    [Parameter(Mandatory)][string]$Newer,
    [Parameter(Mandatory)][string]$Out
)

$ErrorActionPreference = 'Stop'
if ($env:CI -ne 'true') { throw 'This replaces the installed OpenWhisper. Set CI=true if you mean it.' }
$App = (Resolve-Path $App).Path
$Newer = (Resolve-Path $Newer).Path
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path
Set-Location (Join-Path $PSScriptRoot '../..')
Get-ChildItem env:OPENWHISPER_* | Remove-Item

$home_ = Join-Path $env:LOCALAPPDATA 'Programs\OpenWhisper'
$installed = Join-Path $home_ 'OpenWhisper.exe'
$log = Join-Path $env:LOCALAPPDATA 'OpenWhisper\OpenWhisper.log'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Save-Picture([string]$name) {
    $frame = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $picture = [Drawing.Bitmap]::new($frame.Width, $frame.Height)
    $canvas = [Drawing.Graphics]::FromImage($picture)
    $canvas.CopyFromScreen($frame.Location, [Drawing.Point]::Empty, $frame.Size)
    $picture.Save((Join-Path $Out "$name.png"))
    $canvas.Dispose()
    $picture.Dispose()
}

function Check([bool]$condition, [string]$what) {
    if ($condition) { Write-Host "  ok    $what"; return }
    Write-Host "  FAIL  $what"
    Save-Picture 'fail'
    if (Test-Path $log) { Get-Content $log -Encoding utf8 | Write-Host }
    Get-Process | Where-Object ProcessName -like 'OpenWhisper*' | Format-List Id, Path, StartTime | Out-String | Write-Host
    Get-ChildItem $home_ -Force -ErrorAction SilentlyContinue | Out-String | Write-Host
    exit 1
}

function Wait-Until([scriptblock]$condition, [int]$seconds = 20) {
    for ($end = (Get-Date).AddSeconds($seconds); (Get-Date) -lt $end; Start-Sleep -Milliseconds 200) { if (& $condition) { return $true } }
    return $false
}

function Get-Running { @(Get-Process OpenWhisper* -ErrorAction SilentlyContinue | Where-Object Path -eq $installed) }
function Get-Shortcut { @(Get-ChildItem "$env:APPDATA\Microsoft\Windows\Start Menu\Programs" -Recurse -Filter 'OpenWhisper*.lnk') }
function Get-Entry { Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object DisplayName -like 'OpenWhisper*' }
function Get-Version([string]$path) { (Get-Item -LiteralPath $path).VersionInfo.FileVersion }

function Save-Download([string]$from) {
    # A browser marks what it downloads, and appends a number to the name when
    # there is one already.
    $file = Join-Path $env:USERPROFILE 'Downloads\OpenWhisper (1).exe'
    New-Item -ItemType Directory -Force (Split-Path $file) | Out-Null
    Copy-Item -LiteralPath $from -Destination $file -Force
    Set-Content -LiteralPath $file -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3`r`nHostUrl=https://github.com/"
    return $file
}

function Start-Download([string]$file) {
    # What Windows does after "Run anyway". Started through the shell, the
    # question itself would stop this script.
    $start = [Diagnostics.ProcessStartInfo]::new($file)
    $start.UseShellExecute = $false
    $process = [Diagnostics.Process]::Start($start)
    return $process.WaitForExit(60000)
}

(New-Object -ComObject Shell.Application).MinimizeAll()

Write-Host 'The download'
Check (Start-Download (Save-Download $App)) 'it makes room for the installed copy'
Check (Wait-Until { (Get-Running).Count -eq 1 }) 'which starts'
$first = (Get-Running)[0].Id
Check ((Get-FileHash $installed).Hash -eq (Get-FileHash $App).Hash) 'and is the same file'
Check ($null -eq (Get-Item -LiteralPath $installed -Stream Zone.Identifier -ErrorAction SilentlyContinue)) 'without the mark of a download'
$shortcut = Get-Shortcut
Check ($shortcut.Count -eq 1) 'one entry in the Start menu'
$target = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut[0].FullName).TargetPath
Check ($target -eq $installed) "which leads to it ($target)"
$entry = @(Get-Entry)
Check ($entry.Count -eq 1) 'one entry under Installed apps'
$entry | Format-List DisplayName, DisplayVersion, Publisher, DisplayIcon, UninstallString, QuietUninstallString, EstimatedSize | Out-String | Write-Host
Check ("$(Get-Version $App)." -like "$($entry[0].DisplayVersion).*") "with the version $($entry[0].DisplayVersion)"
Check ($entry[0].UninstallString -like '*OpenWhisper.exe*--uninstall*') 'and a way to remove it'
Check (Wait-Until { Get-Running | Where-Object { [long]$_.MainWindowHandle -ne 0 } }) 'a window is open'
Start-Sleep 3
Save-Picture 'first-start'
Check ((Get-Running).Count -eq 1 -and (Get-Running)[0].Id -eq $first) 'and it keeps running'

Write-Host 'install.ps1 over the running copy'
$env:OPENWHISPER_EXE = $App
# In the PowerShell that every Windows has, the way the README says.
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command 'Get-Content -Raw install.ps1 | Invoke-Expression' | Write-Host
Remove-Item env:OPENWHISPER_EXE
Check (Wait-Until { $now = Get-Running; $now.Count -eq 1 -and $now[0].Id -ne $first }) 'the new copy runs, the old one has gone'
$second = (Get-Running)[0].Id

Write-Host 'A newer version'
Check (Start-Download (Save-Download $Newer)) 'it installs itself'
Check (Wait-Until { $now = Get-Running; $now.Count -eq 1 -and $now[0].Id -ne $second }) 'the new copy runs, the old one has gone'
Check ((Get-Version $installed) -eq (Get-Version $Newer)) "it is version $(Get-Version $installed)"
Check (@(Get-Entry).Count -eq 1 -and "$(Get-Version $Newer)." -like "$((Get-Entry).DisplayVersion).*") 'as Installed apps says as well'
Check ((Get-Shortcut).Count -eq 1) 'still one entry in the Start menu'
Check (Wait-Until { @(Get-ChildItem $home_ -Force).Count -eq 1 }) 'nothing is left lying around'
Save-Picture 'updated'

Write-Host 'An older version'
$third = (Get-Running)[0].Id
Check (Start-Download (Save-Download $App)) 'somebody opens the old download again'
Check (Wait-Until { (Get-Running).Count -eq 1 }) 'one copy runs'
Start-Sleep 2
Check ((Get-Version $installed) -eq (Get-Version $Newer)) "the newer one stays ($third, now $((Get-Running)[0].Id))"

Write-Host 'Removing it'
# A fresh Windows has no such list yet.
if (-not (Test-Path $run)) { New-Item $run | Out-Null }
New-ItemProperty $run -Name OpenWhisper -Value "`"$installed`"" -Force | Out-Null
$remove = Start-Process $installed -ArgumentList '--uninstall', '--quiet' -PassThru
Check ($remove.WaitForExit(60000)) 'it asks nothing'
Check (Wait-Until { -not (Get-Running) }) 'it no longer runs'
Check (Wait-Until { -not (Test-Path $home_) }) 'the program has gone, and its folder'
Check (-not (Get-Shortcut)) 'the entry in the Start menu too'
Check (-not (Get-Entry)) 'and the one under Installed apps'
Check ($null -eq (Get-ItemProperty $run).PSObject.Properties['OpenWhisper']) 'nothing starts at login'
Write-Host "        history and settings: $(if (Test-Path (Split-Path $log)) { 'kept' } else { 'removed' })"
