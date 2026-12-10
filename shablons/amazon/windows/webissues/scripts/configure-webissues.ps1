#Requires -RunAsAdministrator
$ErrorActionPreference = "Stop"

$env:Path = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User")

$chars = (48..57) + (65..90) + (97..122)
$dbPass    = -join ($chars | Get-Random -Count 20 | ForEach-Object { [char]$_ })
$adminPass = -join ($chars | Get-Random -Count 12 | ForEach-Object { [char]$_ })
$webRoot   = "C:\webissues\www"

Write-Host "[1/5] Configuring PHP..."
$phpDir = Split-Path (Get-Command php.exe).Source
$phpIni = "$phpDir\php.ini"
Copy-Item "$phpDir\php.ini-production" $phpIni -Force

$ini = Get-Content $phpIni -Raw
$ini = $ini -replace ';extension_dir = "ext"', 'extension_dir = "ext"'
foreach ($ext in @("curl", "fileinfo", "gd", "mbstring", "mysqli", "openssl", "pdo_mysql", "zip")) {
    $ini = $ini -replace ";extension=$ext", "extension=$ext"
}
$ini = $ini -replace 'upload_max_filesize = 2M', 'upload_max_filesize = 64M'
$ini = $ini -replace 'post_max_size = 8M', 'post_max_size = 64M'
Set-Content $phpIni $ini -Encoding ASCII

Write-Host "[2/5] Configuring Apache..."
$apacheSvc  = Get-CimInstance Win32_Service | Where-Object { $_.Name -like "Apache*" } | Select-Object -First 1
$httpdExe   = ($apacheSvc.PathName -replace '"', '') -replace '\s+-k\s+runservice.*$', ''
$apacheDir  = Split-Path -Parent (Split-Path -Parent $httpdExe)
$httpdConf  = Join-Path $apacheDir "conf\httpd.conf"
$phpDllItem = Get-ChildItem -Path $phpDir -Filter "php*apache2_4.dll" | Select-Object -First 1
if (-not $phpDllItem) {
    throw "php*apache2_4.dll not found in $phpDir"
}
$phpDll = $phpDllItem.FullName

$phpDirFwd  = $phpDir -replace '\\', '/'
$phpDllFwd  = $phpDll -replace '\\', '/'
$webRootFwd = $webRoot -replace '\\', '/'

$conf = Get-Content $httpdConf -Raw
$conf = $conf -replace '#LoadModule rewrite_module modules/mod_rewrite.so', 'LoadModule rewrite_module modules/mod_rewrite.so'
$conf = $conf -replace 'DirectoryIndex index.html', 'DirectoryIndex index.php index.html'
$conf = $conf -replace 'DocumentRoot "[^"]+"', "DocumentRoot `"$webRootFwd`""
$conf = $conf -replace '<Directory "[^"]+/htdocs">', "<Directory `"$webRootFwd`">"
$conf = $conf -replace 'AllowOverride None', 'AllowOverride All'

$conf += @"

LoadModule php_module "$phpDllFwd"
AddHandler application/x-httpd-php .php
PHPIniDir "$phpDirFwd"
"@
Set-Content $httpdConf $conf -Encoding ASCII

& $httpdExe -t
if ($LASTEXITCODE -ne 0) {
    throw "Apache configuration test failed"
}

$apacheSvc = Get-Service Apache* | Select-Object -First 1
Set-Service $apacheSvc.Name -StartupType Automatic
Restart-Service $apacheSvc.Name -Force

Write-Host "[3/5] Creating MariaDB database..."
$mariaSvc = Get-Service MariaDB*, MySQL* | Select-Object -First 1
Set-Service $mariaSvc.Name -StartupType Automatic
Start-Service $mariaSvc.Name

$mysqlExe = (Get-ChildItem "C:\Program Files\MariaDB*" -Filter "mysql.exe" -Recurse | Select-Object -First 1).FullName
$sqlFile  = "$env:TEMP\setup.sql"

@"
CREATE DATABASE IF NOT EXISTS webissues CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'webissues'@'localhost' IDENTIFIED BY '$dbPass';
GRANT ALL PRIVILEGES ON webissues.* TO 'webissues'@'localhost';
FLUSH PRIVILEGES;
"@ | Set-Content $sqlFile -Encoding ASCII

& $mysqlExe -u root -e "SOURCE $($sqlFile -replace '\\', '/');"
Remove-Item $sqlFile -Force

Write-Host "[4/5] Running automated WebIssues setup wizard..."
$setupUrl = "http://127.0.0.1/setup.php"
try {
    $page = Invoke-WebRequest -Uri $setupUrl -SessionVariable session -UseBasicParsing
    for ($step = 1; $step -le 5; $step++) {
        if ($page.Content -notmatch '<form') { break }

        $fields = @{}
        foreach ($input in [regex]::Matches($page.Content, '<input[^>]+>')) {
            if ($input.Value -match 'name="([^"]+)"') {
                $name = $Matches[1]
                $val  = if ($input.Value -match 'value="([^"]*)"') { $Matches[1] } else { "" }
                $fields[$name] = $val
            }
        }

        if ($fields.ContainsKey("db_host"))         { $fields["db_host"]         = "localhost" }
        if ($fields.ContainsKey("db_name"))         { $fields["db_name"]         = "webissues" }
        if ($fields.ContainsKey("db_user"))         { $fields["db_user"]         = "webissues" }
        if ($fields.ContainsKey("db_password"))     { $fields["db_password"]     = $dbPass }
        if ($fields.ContainsKey("site_name"))       { $fields["site_name"]       = "WebIssues Portal" }
        if ($fields.ContainsKey("admin_login"))     { $fields["admin_login"]     = "admin" }
        if ($fields.ContainsKey("admin_name"))      { $fields["admin_name"]      = "Administrator" }
        if ($fields.ContainsKey("admin_password"))  { $fields["admin_password"]  = $adminPass }
        if ($fields.ContainsKey("admin_password2")) { $fields["admin_password2"] = $adminPass }

        $page = Invoke-WebRequest -Uri $setupUrl -Method Post -Body $fields -WebSession $session -UseBasicParsing
    }
} catch {
    Write-Warning "Web setup wizard step notice: $($_.Exception.Message)"
}

Write-Host "[5/5] Creating Desktop shortcut and credentials file..."
New-NetFirewallRule -DisplayName "WebIssues HTTP" -Direction Inbound -Protocol TCP -LocalPort 80 -Action Allow -ErrorAction SilentlyContinue | Out-Null

$desktop = "C:\Users\Public\Desktop"
@"
[InternetShortcut]
URL=http://localhost/
"@ | Set-Content "$desktop\WebIssues.url" -Encoding ASCII

@"
WebIssues is ready to use.

1. Press Enter on the "WebIssues" icon on your Desktop.
2. Log in with:
   URL:      http://localhost/
   Login:    admin
   Password: $adminPass
"@ | Set-Content "$desktop\WebIssues-Login.txt" -Encoding ASCII

Write-Host "Configuration step completed."