$ErrorActionPreference = "Stop"
$ProgressPreference    = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$JavaDir     = "C:\java"
$ServerDir   = "C:\minecraft\server"
$ServerArgs  = "-Xmx1024M -Xms1024M -jar server.jar nogui"
$ServiceName = "minecraft"
$ServerPort  = 25565


function Get-LatestVersion {
    $manifest = Invoke-RestMethod "https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"
    $latest   = $manifest.latest.release
    $url      = ($manifest.versions | Where-Object id -eq $latest).url
    return Invoke-RestMethod $url
}

function Install-Java($majorVersion) {
    $zip = "C:\Windows\Temp\jdk.zip"
    $tmp = "C:\Windows\Temp\jdk"

    Invoke-WebRequest "https://api.adoptium.net/v3/binary/latest/$majorVersion/ga/windows/x64/jdk/hotspot/normal/eclipse" -OutFile $zip
    Expand-Archive $zip -DestinationPath $tmp -Force

    New-Item -ItemType Directory -Path $JavaDir -Force | Out-Null
    Move-Item "$tmp\*\*" $JavaDir -Force
    Remove-Item $zip, $tmp -Recurse -Force
}

function Start-MinecraftServer($arguments, $logName) {
    $params = @{
        FilePath               = "$JavaDir\bin\java.exe"
        ArgumentList           = $arguments
        WorkingDirectory       = $ServerDir
        WindowStyle            = "Hidden"
        PassThru               = $true
        RedirectStandardOutput = "$ServerDir\$logName.out"
        RedirectStandardError  = "$ServerDir\$logName.err"
    }
    return Start-Process @params
}

function Accept-Eula {
    $process = Start-MinecraftServer "-jar server.jar nogui" "first-run"
    $process.WaitForExit()
    Set-Content "$ServerDir\eula.txt" "eula=true"
}

function Generate-World {
    $process = Start-MinecraftServer $ServerArgs "server"

    $started = $false
    for ($i = 0; $i -lt 100 -and -not $started; $i++) {
        $started = (Get-Content "$ServerDir\server.out" -ErrorAction SilentlyContinue) -match "Done"
        if (-not $started) { Start-Sleep -Seconds 3 }
    }

    Stop-Process -Id $process.Id -Force
    if (-not $started) { throw "Minecraft server did not start in time" }
}

function Register-Service {
    Set-ExecutionPolicy Bypass -Scope Process -Force
    Invoke-Expression ((New-Object Net.WebClient).DownloadString("https://community.chocolatey.org/install.ps1"))
    & "C:\ProgramData\chocolatey\bin\choco.exe" install nssm -y --no-progress
    if ($LASTEXITCODE -ne 0) { throw "NSSM installation failed" }

    $nssm = "C:\ProgramData\chocolatey\bin\nssm.exe"
    & $nssm install $ServiceName "$JavaDir\bin\java.exe" $ServerArgs
    & $nssm set $ServiceName AppDirectory $ServerDir
    & $nssm set $ServiceName Start SERVICE_AUTO_START
    & $nssm set $ServiceName AppExit Default Restart
    & $nssm set $ServiceName AppRestartDelay 10000
}


$version = Get-LatestVersion

Install-Java $version.javaVersion.majorVersion

New-Item -ItemType Directory -Path $ServerDir -Force | Out-Null
Invoke-WebRequest $version.downloads.server.url -OutFile "$ServerDir\server.jar"

Accept-Eula
Generate-World
Register-Service

netsh advfirewall firewall add rule name="Minecraft" dir=in action=allow protocol=TCP localport=$ServerPort
