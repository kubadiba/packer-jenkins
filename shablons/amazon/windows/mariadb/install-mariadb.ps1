$ErrorActionPreference = "Stop"

Set-ExecutionPolicy Bypass -Scope Process -Force
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-Expression ((New-Object Net.WebClient).DownloadString("https://community.chocolatey.org/install.ps1"))

& "C:\ProgramData\chocolatey\bin\choco.exe" install mariadb -y --no-progress
if ($LASTEXITCODE -ne 0) { throw "MariaDB installation failed" }

$service = Get-CimInstance Win32_Service | Where-Object { $_.PathName -like "*mysqld*" } | Select-Object -First 1
if (-not $service) { throw "MariaDB service was not found" }
Set-Service -Name $service.Name -StartupType Automatic
Write-Host "MariaDB service: $($service.Name)"
