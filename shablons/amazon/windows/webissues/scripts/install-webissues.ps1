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
choco install apache-httpd -y --no-progress

Write-Host "[3/3] Resolving latest WebIssues release dynamically..."
$headers = @{
    "Accept"     = "application/vnd.github+json"
    "User-Agent" = "Packer-WebIssues"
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

$extractedRoot = Get-ChildItem "$tmpDir\unzipped" -Directory | Select-Object -First 1
$sourceDir = if ($extractedRoot) { $extractedRoot.FullName } else { "$tmpDir\unzipped" }
Copy-Item "$sourceDir\*" -Destination $webRoot -Recurse -Force

if (-not (Test-Path (Join-Path $webRoot "index.php"))) {
    $nestedIndex = Get-ChildItem -Path $webRoot -Filter "index.php" -Recurse | Select-Object -First 1
    if ($nestedIndex) {
        $nestedDir = Split-Path -Parent $nestedIndex.FullName
        Copy-Item "$nestedDir\*" -Destination $webRoot -Recurse -Force
    }
}

$exeAsset = $targetRelease.assets | Where-Object { $_.name -match 'win(32|64)\.exe$' } | Select-Object -First 1
if ($exeAsset) {
    $installer = "$tmpDir\$($exeAsset.name)"
    Invoke-WebRequest -Uri $exeAsset.browser_download_url -OutFile $installer -UseBasicParsing
    Start-Process -FilePath $installer -ArgumentList "/VERYSILENT", "/NORESTART" -Wait
}

Remove-Item $tmpDir -Recurse -Force
Write-Host "Installation step completed ($($targetRelease.tag_name))."