<# 
.SYNOPSIS
  Install or update Sysmon and apply Olaf Hartong's modular config.

.NOTES
  - Run as Administrator.
  - Downloads latest Sysmon.zip from Microsoft Sysinternals.
  - If Sysmon is already installed:
      * Upgrades the binary if a newer one is available (using -i).
      * Updates the running config (using -c).
#>

#--- Settings
$sysmonZipUrl       = "https://download.sysinternals.com/files/Sysmon.zip"
$workRoot           = Join-Path $env:WINDIR "Temp\Sysmon-Setup"
$zipPath            = Join-Path $workRoot "Sysmon.zip"
$extractPath        = Join-Path $workRoot "Extracted"
$downloadedExePath  = Join-Path $extractPath "Sysmon64.exe"
$installedExePath   = Join-Path $env:WINDIR "Sysmon64.exe"     # Default install path used by Sysmon
$configUrl          = "https://raw.githubusercontent.com/olafhartong/sysmon-modular/master/sysmonconfig.xml"
$configPath         = Join-Path $env:WINDIR "config.xml"

#--- Ensure admin
if (-not ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole] "Administrator")) {
    Write-Error "Please run this script in an elevated PowerShell session (Run as Administrator)."
    exit 1
}

#--- Prefer modern TLS (for Invoke-WebRequest on older hosts)
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

#--- Prep workspace
New-Item -ItemType Directory -Force -Path $workRoot, $extractPath | Out-Null

#--- Download Sysmon.zip
Write-Host "Downloading Sysmon package..." 
Invoke-WebRequest -Uri $sysmonZipUrl -OutFile $zipPath -UseBasicParsing

#--- Extract Sysmon.zip
Write-Host "Extracting Sysmon package..."
Expand-Archive -Path $zipPath -DestinationPath $extractPath -Force

#--- Download (or refresh) Olaf Hartong's modular config to C:\Windows\config.xml
Write-Host "Downloading Sysmon config..."
Invoke-WebRequest -Uri $configUrl -OutFile $configPath -UseBasicParsing

#--- Helper: get version from a Sysmon64.exe path (returns [version] or $null)
function Get-SysmonVersion {
    param([string]$Path)
    if (Test-Path $Path) {
        try { return [version](Get-Item $Path).VersionInfo.FileVersion } catch { return $null }
    } else { return $null }
}

$downloadedVer = Get-SysmonVersion -Path $downloadedExePath
$installedVer  = Get-SysmonVersion -Path $installedExePath

if ($installedVer) {
    Write-Host "Detected existing Sysmon installation: $installedVer"
    if ($downloadedVer -and ($downloadedVer -gt $installedVer)) {
        Write-Host "Updating Sysmon binary to $downloadedVer and (re)applying config..."
        # Run the freshly downloaded binary with -i; Sysmon will update the driver/service in place.
        Start-Process -FilePath $downloadedExePath -ArgumentList "-accepteula -i `"$configPath`"" -Wait -Verb RunAs
    } else {
        Write-Host "Sysmon binary already up-to-date. Refreshing running configuration..."
        # Use currently installed binary to update config without reinstall
        Start-Process -FilePath $installedExePath -ArgumentList "-c `"$configPath`"" -Wait -Verb RunAs
    }
} else {
    Write-Host "No existing Sysmon found. Installing $downloadedVer..."
    Start-Process -FilePath $downloadedExePath -ArgumentList "-accepteula -i `"$configPath`"" -Wait -Verb RunAs
}

#--- Basic status output
Write-Host "`nSysmon status:"
try {
    sc.exe query sysmon64 | Out-String | Write-Host
} catch {
    Write-Warning "Couldn't query the Sysmon service status. Sysmon may still be installing."
}

Write-Host "`nDone."
