#Requires -RunAsAdministrator
$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

Write-Host "[1/3] Installing Chocolatey..."
if (-not (Get-Command choco.exe -ErrorAction SilentlyContinue)) {
    Set-ExecutionPolicy Bypass -Scope Process -Force
    $chocoScript = (New-Object System.Net.WebClient).DownloadString("https://community.chocolatey.org/install.ps1")
    Invoke-Expression $chocoScript
}
$env:Path += ";$env:ALLUSERSPROFILE\chocolatey\bin"

Write-Host "[2/3] Installing MariaDB, PHP, and Apache..."
choco install mariadb --version=11.4.4 -y --no-progress
choco install php --version=8.3.14 --params='"/ThreadSafe"' -y --no-progress
if (-not (Get-ChildItem "C:\tools\php83" -Filter "php*apache2_4.dll" -ErrorAction SilentlyContinue)) {
    $tsZip = "$env:TEMP\php-8.3.14-Win32-vs16-x64.zip"
    Invoke-WebRequest -Uri "https://windows.php.net/downloads/releases/archives/php-8.3.14-Win32-vs16-x64.zip" -Headers @{ "User-Agent" = "Packer" } -OutFile $tsZip -UseBasicParsing
    Expand-Archive -Path $tsZip -DestinationPath "C:\tools\php83" -Force
    Remove-Item $tsZip -Force
}
choco install apache-httpd -y --no-progress

Write-Host "[3/3] Downloading WebIssues..."
$headers = @{
    "Accept"     = "application/vnd.github+json"
    "User-Agent" = "Packer"
}
$releases = Invoke-RestMethod -Uri "https://api.github.com/repos/mimecorg/webissues/releases" -Headers $headers
$targetRelease = $releases |
    Where-Object { -not $_.draft -and -not $_.prerelease -and ($_.assets | Where-Object { $_.name -match '^webissues-server-.*\.zip$' }) } |
    Select-Object -First 1

if (-not $targetRelease) {
    throw "Failed to find a WebIssues release containing webissues-server zip asset"
}

$zipAsset = $targetRelease.assets | Where-Object { $_.name -match '^webissues-server-.*\.zip$' } | Select-Object -First 1
if (-not $zipAsset -or [string]::IsNullOrWhiteSpace($zipAsset.browser_download_url)) {
    throw "Failed to resolve webissues-server zip download URL"
}

$tmpDir = "$env:TEMP\webissues"
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

$zipFile = "$tmpDir\$($zipAsset.name)"
Invoke-WebRequest -Uri $zipAsset.browser_download_url -OutFile $zipFile -UseBasicParsing
Expand-Archive -Path $zipFile -DestinationPath "$tmpDir\unzipped" -Force

$webRoot = "C:\webissues\www"
New-Item -ItemType Directory -Path $webRoot -Force | Out-Null
$extractedFolder = Get-ChildItem "$tmpDir\unzipped" -Directory | Select-Object -First 1
Copy-Item "$($extractedFolder.FullName)\*" -Destination $webRoot -Recurse -Force

$exeAsset = $targetRelease.assets | Where-Object { $_.name -match 'win(32|64)\.exe$' } | Select-Object -First 1
if ($exeAsset) {
    $installer = "$tmpDir\$($exeAsset.name)"
    Invoke-WebRequest -Uri $exeAsset.browser_download_url -OutFile $installer -UseBasicParsing
    Start-Process -FilePath $installer -ArgumentList "/VERYSILENT", "/NORESTART" -Wait
}

Remove-Item $tmpDir -Recurse -Force
Write-Host "Installation step completed."
