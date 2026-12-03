$ErrorActionPreference = "Stop"

$WorkDir  = "C:\ProgramData\mariadb-init"
$LockFile = "$WorkDir\creds-initialized"
$CredFile = "$WorkDir\mariadb_credentials.txt"
$DbUser   = "dbadmin"

if (Test-Path $LockFile) { exit 0 }

function New-RandomPassword {
    $chars = [char[]]"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
    $bytes = New-Object byte[] 20
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
}

$mysql = Get-ChildItem "C:\Program Files\MariaDB*\bin" -Include "mariadb.exe","mysql.exe" -Recurse |
    Select-Object -First 1 -ExpandProperty FullName
if (-not $mysql) { throw "MariaDB client was not found" }

for ($i = 1; $i -le 30; $i++) {
    & $mysql -u root -e "SELECT 1;" 2>$null
    if ($LASTEXITCODE -eq 0) { break }
    Start-Sleep -Seconds 2
}

$dbPass   = New-RandomPassword
$rootPass = New-RandomPassword

$sql = @"
ALTER USER 'root'@'localhost' IDENTIFIED VIA mysql_native_password USING PASSWORD('$rootPass');
CREATE USER IF NOT EXISTS '$DbUser'@'localhost' IDENTIFIED BY '$dbPass';
GRANT ALL PRIVILEGES ON *.* TO '$DbUser'@'localhost' WITH GRANT OPTION;
FLUSH PRIVILEGES;
"@
$sql | & $mysql -u root

@"
MARIADB_ROOT_PASSWORD=$rootPass
MARIADB_USER=$DbUser
MARIADB_PASSWORD=$dbPass
GENERATED_AT=$((Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ"))
"@ | Set-Content -Path $CredFile

icacls $CredFile /inheritance:r /grant:r "Administrators:F" "SYSTEM:F" | Out-Null

Set-Content -Path $LockFile -Value "1"
