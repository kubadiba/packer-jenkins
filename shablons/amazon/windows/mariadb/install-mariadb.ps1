$ErrorActionPreference = "Stop"

Set-ExecutionPolicy Bypass -Scope Process -Force
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-Expression ((New-Object Net.WebClient).DownloadString("https://community.chocolatey.org/install.ps1"))

& "C:\ProgramData\chocolatey\bin\choco.exe" install mariadb -y --no-progress
if ($LASTEXITCODE -ne 0) { throw "MariaDB installation failed" }

$service = Get-Service -Name "MariaDB*" | Select-Object -First 1
Set-Service -Name $service.Name -StartupType Automatic
