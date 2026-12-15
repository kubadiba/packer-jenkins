$ErrorActionPreference = "Stop"

$env:Path = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User")
$webRoot = "C:\webissues\www"

Write-Host "[1/4] Configuring PHP..."
$phpCmd = Get-Command php.exe -ErrorAction SilentlyContinue
if (-not $phpCmd) {
    $phpCmd = Get-ChildItem "C:\ProgramData\chocolatey\lib\php*\tools\php.exe", "C:\tools\php*\php.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
}
if (-not $phpCmd) { throw "php.exe not found" }

$phpPath = if ($phpCmd.FullName) { $phpCmd.FullName } else { $phpCmd.Source }
$phpDir = Split-Path -Parent $phpPath
$phpIni = "$phpDir\php.ini"
if (Test-Path "$phpDir\php.ini-production") {
    Copy-Item "$phpDir\php.ini-production" $phpIni -Force
}

$ini = Get-Content $phpIni -Raw
$ini = $ini -replace ';extension_dir = "ext"', 'extension_dir = "ext"'
foreach ($ext in @("curl", "fileinfo", "gd", "mbstring", "mysqli", "openssl", "pdo_mysql", "zip")) {
    $ini = $ini -replace ";extension=$ext", "extension=$ext"
}
$ini = $ini -replace 'upload_max_filesize = 2M', 'upload_max_filesize = 64M'
$ini = $ini -replace 'post_max_size = 8M', 'post_max_size = 64M'
Set-Content $phpIni $ini -Encoding ASCII

Write-Host "[2/4] Configuring Apache..."
$apacheSvc = Get-CimInstance Win32_Service | Where-Object { $_.Name -like "Apache*" } | Select-Object -First 1
if (-not $apacheSvc) { throw "Apache service not found" }

$httpdExe  = ($apacheSvc.PathName -replace '"', '') -replace '\s+-k\s+runservice.*$', ''
$apacheDir = Split-Path -Parent (Split-Path -Parent $httpdExe)
$httpdConf = Join-Path $apacheDir "conf\httpd.conf"

$phpTsItem  = Get-ChildItem -Path $phpDir -Filter "php*ts.dll" | Select-Object -First 1
$phpDllItem = Get-ChildItem -Path $phpDir -Filter "php*apache2_4.dll" | Select-Object -First 1
if (-not $phpTsItem -or -not $phpDllItem) {
    throw "Thread Safe PHP DLLs not found in $phpDir"
}

$extraLoadFiles = @("libcrypto-3-x64.dll", "libssl-3-x64.dll", "libssh2.dll", "nghttp2.dll") |
    ForEach-Object { Join-Path $phpDir $_ } |
    Where-Object { Test-Path $_ } |
    ForEach-Object { "LoadFile `"$($_ -replace '\\', '/')`"" }

$phpDirFwd  = $phpDir -replace '\\', '/'
$phpTsFwd   = $phpTsItem.FullName -replace '\\', '/'
$phpDllFwd  = $phpDllItem.FullName -replace '\\', '/'
$webRootFwd = $webRoot -replace '\\', '/'

$conf = Get-Content $httpdConf -Raw
$conf = $conf -replace '(?m)^Define SRVPORT\s+\d+', 'Define SRVPORT 80'
$conf = $conf -replace '(?m)^Listen\s+.*$', 'Listen 80'
$conf = $conf -replace '#ServerName www\.example\.com:80', 'ServerName localhost:80'
$conf = $conf -replace '#LoadModule rewrite_module modules/mod_rewrite.so', 'LoadModule rewrite_module modules/mod_rewrite.so'
$conf = $conf -replace 'DirectoryIndex index.html', 'DirectoryIndex index.php index.html'
$conf = $conf -replace 'DocumentRoot "[^"]+"', "DocumentRoot `"$webRootFwd`""
$conf = $conf -replace '<Directory "[^"]+/htdocs">', "<Directory `"$webRootFwd`">"
$conf = $conf -replace 'AllowOverride None', 'AllowOverride All'

if ($conf -notmatch 'LoadModule php_module') {
    $extraBlock = ($extraLoadFiles -join "`r`n")
    $conf += @"

$extraBlock
LoadFile "$phpTsFwd"
LoadModule php_module "$phpDllFwd"
AddHandler application/x-httpd-php .php
PHPIniDir "$phpDirFwd"
"@
}
Set-Content $httpdConf $conf -Encoding ASCII

& $httpdExe -t
if ($LASTEXITCODE -ne 0) {
    throw "Apache configuration test failed"
}

$apacheService = Get-Service Apache* | Select-Object -First 1
Set-Service $apacheService.Name -StartupType Automatic
Restart-Service $apacheService.Name -Force

$mariaService = Get-Service MariaDB*, MySQL* | Select-Object -First 1
if ($mariaService) {
    Set-Service $mariaService.Name -StartupType Automatic
    Start-Service $mariaService.Name
}

Write-Host "[3/4] Verifying local Apache and PHP response..."
$ready = $false
$lastError = ""
for ($i = 1; $i -le 20; $i++) {
    try {
        $resp = Invoke-WebRequest -Uri "http://127.0.0.1/" -UseBasicParsing -TimeoutSec 5
        if ($resp.StatusCode -eq 200) {
            $ready = $true
            break
        }
    } catch {
        $lastError = $_.Exception.Message
        Start-Sleep -Seconds 2
    }
}
if (-not $ready) {
    $svcStatus = (Get-Service Apache* | Select-Object -First 1).Status
    $errLog = Join-Path $apacheDir "logs\error.log"
    if (Test-Path $errLog) {
        Get-Content $errLog -Tail 40 | ForEach-Object { Write-Host "APACHE_LOG: $_" }
    }
    throw "Apache did not respond on http://127.0.0.1/ (Service: $svcStatus, Error: $lastError)"
}

New-NetFirewallRule -DisplayName "WebIssues HTTP" -Direction Inbound -Protocol TCP -LocalPort 80 -Action Allow -ErrorAction SilentlyContinue | Out-Null

Write-Host "[4/4] Registering first-boot zero-touch setup task..."
New-Item -ItemType Directory -Path "C:\webissues" -Force | Out-Null

$firstBootScript = @'
$ErrorActionPreference = "Stop"
Start-Transcript -Path "C:\webissues\first-boot.log" -Append

for ($i = 1; $i -le 45; $i++) {
    $maria  = Get-Service MariaDB*, MySQL* -ErrorAction SilentlyContinue | Select-Object -First 1
    $apache = Get-Service Apache* -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($maria -and $maria.Status -eq "Running" -and $apache -and $apache.Status -eq "Running") {
        break
    }
    Start-Sleep -Seconds 2
}

$chars = (48..57) + (65..90) + (97..122)
$dbPass    = -join ($chars | Get-Random -Count 20 | ForEach-Object { [char]$_ })
$adminPass = -join ($chars | Get-Random -Count 12 | ForEach-Object { [char]$_ })

$mysqlExe = (Get-ChildItem "C:\Program Files\MariaDB*" -Filter "mysql.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
if (-not $mysqlExe) { throw "mysql.exe not found" }

$sqlFile = "$env:TEMP\setup.sql"
@"
DROP DATABASE IF EXISTS webissues;
CREATE DATABASE webissues CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'webissues'@'localhost' IDENTIFIED BY '$dbPass';
ALTER USER 'webissues'@'localhost' IDENTIFIED BY '$dbPass';
GRANT ALL PRIVILEGES ON webissues.* TO 'webissues'@'localhost';
FLUSH PRIVILEGES;
"@ | Set-Content $sqlFile -Encoding ASCII

& $mysqlExe -u root -e "SOURCE $($sqlFile -replace '\\', '/');"
Remove-Item $sqlFile -Force -ErrorAction SilentlyContinue

$session = $null
$page = Invoke-WebRequest -Uri "http://127.0.0.1/" -SessionVariable session -UseBasicParsing
for ($step = 1; $step -le 8; $step++) {
    if ($page.Content -notmatch '<form') { break }

    $fields = @{}
    foreach ($input in [regex]::Matches($page.Content, '<input[^>]+>')) {
        if ($input.Value -match 'name="([^"]+)"') {
            $name = $Matches[1]
            $val  = if ($input.Value -match 'value="([^"]*)"') { $Matches[1] } else { "" }
            $fields[$name] = $val
        }
    }
    foreach ($select in [regex]::Matches($page.Content, '<select[^>]*name="([^"]+)"[^>]*>([\s\S]*?)</select>')) {
        $sName = $select.Groups[1].Value
        $sBody = $select.Groups[2].Value
        if ($sBody -match '<option[^>]*selected[^>]*value="([^"]*)"') {
            $fields[$sName] = $Matches[1]
        } elseif ($sBody -match '<option[^>]*value="([^"]*)"') {
            $fields[$sName] = $Matches[1]
        }
    }

    if ($fields.ContainsKey("db_host"))         { $fields["db_host"]         = "localhost" }
    if ($fields.ContainsKey("db_name"))         { $fields["db_name"]         = "webissues" }
    if ($fields.ContainsKey("db_user"))         { $fields["db_user"]         = "webissues" }
    if ($fields.ContainsKey("db_password"))     { $fields["db_password"]     = $dbPass }
    if ($fields.ContainsKey("site_name"))       { $fields["site_name"]       = "WebIssues Portal" }
    if ($fields.ContainsKey("server_name"))     { $fields["server_name"]     = "WebIssues Portal" }
    if ($fields.ContainsKey("admin_login"))     { $fields["admin_login"]     = "admin" }
    if ($fields.ContainsKey("admin_name"))      { $fields["admin_name"]      = "Administrator" }
    if ($fields.ContainsKey("admin_email"))     { $fields["admin_email"]     = "admin@example.com" }
    if ($fields.ContainsKey("admin_password"))  { $fields["admin_password"]  = $adminPass }
    if ($fields.ContainsKey("admin_password2")) { $fields["admin_password2"] = $adminPass }

    $targetUri = $page.BaseResponse.ResponseUri.AbsoluteUri
    $page = Invoke-WebRequest -Uri $targetUri -Method Post -Body $fields -WebSession $session -UseBasicParsing
}

$desktop = "C:\Users\Public\Desktop"
@"
[InternetShortcut]
URL=http://localhost/
"@ | Set-Content "$desktop\WebIssues.url" -Encoding ASCII

@"
WebIssues is ready to use. No setup required.

1. Press Enter on the "WebIssues" icon on your Desktop.
2. Log in with:
   URL:      http://localhost/
   Login:    admin
   Password: $adminPass
"@ | Set-Content "$desktop\WebIssues-Login.txt" -Encoding ASCII

schtasks.exe /Delete /TN "WebIssuesFirstBoot" /F | Out-Null
Stop-Transcript
'@

Set-Content "C:\webissues\first-boot.ps1" $firstBootScript -Encoding ASCII
schtasks.exe /Create /TN "WebIssuesFirstBoot" /TR "powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\webissues\first-boot.ps1" /SC ONSTART /RU SYSTEM /RL HIGHEST /F | Out-Null

Write-Host "Configuration step completed."