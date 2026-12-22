# Installs OpenWhisper, or updates it:
#
#   irm https://raw.githubusercontent.com/saschazesiger/OpenWhisper/main/install.ps1 | iex
#
# Downloads the latest release and starts it. The exe puts itself into
# %LOCALAPPDATA%\Programs\OpenWhisper and into the Start menu. Nothing runs as
# administrator. A download by PowerShell carries no mark of the web, so
# SmartScreen shows no warning.

# Everything is in a function, so that half a download does nothing.
function Install-OpenWhisper {
    $ErrorActionPreference = 'Stop'
    # The progress bar makes a download in Windows PowerShell many times slower.
    $ProgressPreference = 'SilentlyContinue'
    $url = 'https://github.com/saschazesiger/OpenWhisper/releases/latest/download/OpenWhisper.exe'

    if ([Environment]::OSVersion.Platform -ne 'Win32NT') {
        Write-Host 'This is the installer for Windows. On a Mac use install.sh.' -ForegroundColor Red
        return
    }
    $framework = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction SilentlyContinue
    if (-not $framework -or $framework.Release -lt 528040) {
        Write-Host 'OpenWhisper needs Windows 10 (version 1903) or newer.' -ForegroundColor Red
        return
    }

    $folder = Join-Path ([IO.Path]::GetTempPath()) ('OpenWhisper-' + [Guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory -Path $folder | Out-Null
        $exe = Join-Path $folder 'OpenWhisper.exe'
        if ($env:OPENWHISPER_EXE) {
            # A build of one's own, and the tests.
            Copy-Item -LiteralPath $env:OPENWHISPER_EXE -Destination $exe
        }
        else {
            Write-Host 'Downloading OpenWhisper ...'
            # Older versions of Windows PowerShell do not offer it by themselves.
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -Uri $url -OutFile $exe -UseBasicParsing
        }
        if ((Get-Item -LiteralPath $exe).VersionInfo.ProductName -ne 'OpenWhisper') {
            throw 'The download is damaged. Please try again.'
        }
        Unblock-File -LiteralPath $exe

        # A copy that is still running saves its work and makes room by itself.
        # Not "-Wait": that would also wait for the app that is started at the end.
        $installer = Start-Process -FilePath $exe -PassThru
        if (-not $installer.WaitForExit(60000)) { throw 'The installation did not come to an end.' }
        Write-Host 'Done. OpenWhisper is open and leads you through the rest.'
    }
    catch {
        # No "exit": it would close the window with the message in it.
        Write-Host "OpenWhisper was not installed: $($_.Exception.Message)" -ForegroundColor Red
    }
    finally {
        Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Install-OpenWhisper
