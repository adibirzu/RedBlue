# ===================== SETTINGS =====================
$MgmtAgentZipUrl = "https://objectstorage.eu-frankfurt-1.oraclecloud.com/p/YOURPARFILE/b/Images/o/oracle.mgmt_agent.250807.1752.Windows-x86_64.zip"
$RspUrl          = "https://objectstorage.eu-frankfurt-1.oraclecloud.com/p/YOURPARFILE/b/Images/o/ABSecOps.rsp"

$RspLocalPath    = "C:\Agents\agent.rsp"
$WorkRoot        = Join-Path $env:TEMP "oci-mgmt-agent-setup"
$ZipPath         = Join-Path $WorkRoot "agent.zip"
$ExtractPath     = Join-Path $WorkRoot "extract"
$CorrettoMsiUrl  = "https://corretto.aws/downloads/latest/amazon-corretto-8-x64-windows-jdk.msi"
$CorrettoMsiPath = Join-Path $WorkRoot "corretto8.msi"
# ====================================================

# Require admin
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Write-Error "Run this script as Administrator."
  exit 1
}

# TLS 1.2 for Invoke-WebRequest
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# Ensure work dirs
New-Item -ItemType Directory -Force -Path $WorkRoot | Out-Null
New-Item -ItemType Directory -Force -Path $ExtractPath | Out-Null
$agentsDir = Split-Path $RspLocalPath -Parent
if (-not (Test-Path $agentsDir)) { New-Item -ItemType Directory -Force -Path $agentsDir | Out-Null }

function Download-File {
  param([string]$Uri,[string]$OutFile)
  try {
    Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UseBasicParsing
  } catch {
    Write-Error "Failed to download $Uri -> $OutFile"
    throw
  }
}

function Expand-Zip {
  param([string]$Zip,[string]$Dest)
  try {
    Expand-Archive -Path $Zip -DestinationPath $Dest -Force
  } catch {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($Zip,$Dest)
  }
}

function Find-Installer {
  param([string]$Root)
  $patterns = @("installer.bat","setup.bat","install*.bat","installer*.bat")
  foreach ($pat in $patterns) {
    $hit = Get-ChildItem -Path $Root -Recurse -Filter $pat -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($hit) { return $hit.FullName }
  }
  return $null
}

function Get-Java8HomePath {
  $paths = @(
    "C:\Program Files\Amazon Corretto",
    "C:\Program Files\Java",
    "C:\Program Files (x86)\Java"
  ) | Where-Object { Test-Path $_ }

  foreach ($base in $paths) {
    $cand = Get-ChildItem -Path $base -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^jdk1\.8\.0' -or $_.Name -match 'corretto.*8' } |
            Sort-Object Name -Descending |
            Select-Object -First 1
    if ($cand -and (Test-Path (Join-Path $cand.FullName 'bin\java.exe'))) {
      return $cand.FullName
    }
  }

  # Registry fallback
  foreach ($key in @(
    'HKLM:\SOFTWARE\JavaSoft\JDK\1.8',
    'HKLM:\SOFTWARE\Amazon Corretto\JDK\1.8'
  )) {
    if (Test-Path $key) {
      try {
        $jh = (Get-ItemProperty -Path $key -ErrorAction Stop).JavaHome
        if ($jh -and (Test-Path (Join-Path $jh 'bin\java.exe'))) { return $jh }
      } catch {}
    }
  }
  return $null
}

function Ensure-Java8 {
  $javaHomePath = Get-Java8HomePath
  if (-not $javaHomePath) {
    Write-Host "Installing Amazon Corretto JDK 8..."
    Download-File -Uri $CorrettoMsiUrl -OutFile $CorrettoMsiPath
    $args = "/i `"$CorrettoMsiPath`" /qn"
    $p = Start-Process msiexec.exe -ArgumentList $args -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "Corretto 8 installation failed with exit code $($p.ExitCode)" }
    Start-Sleep -Seconds 3
    $javaHomePath = Get-Java8HomePath
    if (-not $javaHomePath) { throw "Could not determine JAVA_HOME for JDK 8 after install." }
  } else {
    Write-Host "JDK 8 already present at $javaHomePath"
  }

  # Set JAVA_HOME (Machine) and update PATH (Machine) if needed
  [Environment]::SetEnvironmentVariable("JAVA_HOME", $javaHomePath, "Machine")
  $machinePath = [Environment]::GetEnvironmentVariable("Path","Machine")
  if ($machinePath -notmatch [Regex]::Escape("$javaHomePath\bin")) {
    [Environment]::SetEnvironmentVariable("Path", "$machinePath;$javaHomePath\bin", "Machine")
  }
  # Set for current process so the installer sees it
  $env:JAVA_HOME = $javaHomePath
  if ($env:Path -notmatch [Regex]::Escape("$javaHomePath\bin")) {
    $env:Path = "$env:Path;$javaHomePath\bin"
  }
  Write-Host "JAVA_HOME set to $javaHomePath"
}

# Skip if agent already installed
$svc = Get-Service -Name "mgmt_agent" -ErrorAction SilentlyContinue
if ($svc) {
  Write-Host "OCI Management Agent already installed, skipping."
  exit 0
}

Write-Host "Ensuring Java 8 is available..."
Ensure-Java8

Write-Host "Downloading OCI Management Agent ZIP..."
Download-File -Uri $MgmtAgentZipUrl -OutFile $ZipPath

Write-Host "Downloading RSP file to $RspLocalPath ..."
Download-File -Uri $RspUrl -OutFile $RspLocalPath

Write-Host "Extracting package..."
Expand-Zip -Zip $ZipPath -Dest $ExtractPath

$installer = Find-Installer -Root $ExtractPath
if (-not $installer) {
  Write-Error "Installer not found in extracted package!"
  Get-ChildItem -Path $ExtractPath -Recurse | Format-Table FullName
  exit 1
}

Write-Host "Using installer: $installer"
Write-Host "Running installer with RSP as sole argument..."
Write-Host "=============================================="
Write-Host "$installer $RspLocalPath"
Write-Host "=============================================="

$p = Start-Process -FilePath $installer -ArgumentList @($RspLocalPath) -Wait -PassThru
if ($p.ExitCode -ne 0) { throw "Installer returned exit code $($p.ExitCode)" }

Write-Host "OCI Management Agent installation finished."
exit 0
