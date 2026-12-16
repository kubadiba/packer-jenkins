$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$JenkinsMsiUrl      = 'https://get.jenkins.io/windows-stable/latest/jenkins.msi'
$JenkinsInstallDir  = 'C:\Program Files\Jenkins'
$JenkinsXmlPath     = Join-Path $JenkinsInstallDir 'jenkins.xml'
$JenkinsServiceName = 'Jenkins'
$JenkinsPort        = 8080

$WorkDir    = 'C:\Windows\Temp\jenkins-setup'
$ExtractDir = Join-Path $WorkDir 'extracted'
$MsiPath    = Join-Path $WorkDir 'jenkins.msi'

function Invoke-DownloadWithRetry {
    param(
        [Parameter(Mandatory)][string]$Uri,
        [Parameter(Mandatory)][string]$OutFile,
        [int]$MaxAttempts = 4,
        [int]$DelaySeconds = 5
    )

    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        try {
            Remove-Item -Path $OutFile -Force -ErrorAction SilentlyContinue
            Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UseBasicParsing -TimeoutSec 180
            if ((Test-Path $OutFile) -and (Get-Item $OutFile).Length -ge 1MB) {
                return
            }
            throw "Downloaded file is missing or too small: $OutFile"
        }
        catch {
            if ($attempt -eq $MaxAttempts) {
                throw "Failed to download $Uri after $MaxAttempts attempts: $($_.Exception.Message)"
            }
            Write-Output "Download attempt $attempt failed, retrying in $DelaySeconds seconds..."
            Start-Sleep -Seconds $DelaySeconds
        }
    }
}

function Invoke-Msiexec {
    param([Parameter(Mandatory)][string]$Arguments)

    $process = Start-Process -FilePath 'msiexec.exe' -ArgumentList $Arguments -Wait -NoNewWindow -PassThru
    if ($process.ExitCode -notin 0, 3010) {
        throw "msiexec failed with exit code $($process.ExitCode). Arguments: $Arguments"
    }
}

function Update-SessionEnvironment {
    $machineJavaHome = [System.Environment]::GetEnvironmentVariable('JAVA_HOME', 'Machine')
    if ($machineJavaHome) {
        $env:JAVA_HOME = $machineJavaHome
    }
    $machinePath = [System.Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [System.Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = @($machinePath, $userPath) -join ';'
}

function Get-WarManifest {
    param([Parameter(Mandatory)][string]$WarPath)

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($WarPath)
    try {
        $entry = $zip.GetEntry('META-INF/MANIFEST.MF')
        if (-not $entry) {
            throw 'META-INF/MANIFEST.MF not found inside jenkins.war'
        }
        $reader = New-Object System.IO.StreamReader($entry.Open())
        try {
            return $reader.ReadToEnd()
        }
        finally {
            $reader.Close()
        }
    }
    finally {
        $zip.Dispose()
    }
}

function Get-ManifestJavaVersion {
    param([Parameter(Mandatory)][string]$Manifest)

    $keys = @('Minimum-Java-Version', 'Build-Jdk-Spec', 'Build-Jdk')
    $lines = $Manifest -split "`r?`n"

    foreach ($key in $keys) {
        foreach ($line in $lines) {
            if ($line -match "^${key}:\s*(?:1\.)?(\d+)") {
                return $Matches[1]
            }
        }
    }

    throw 'Cannot detect required Java version from Jenkins WAR manifest'
}

function Test-LocalTcpPort {
    param(
        [Parameter(Mandatory)][int]$Port,
        [int]$TimeoutMs = 1000
    )

    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect('127.0.0.1', $Port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            return $false
        }
        $client.EndConnect($async)
        return $true
    }
    catch {
        return $false
    }
    finally {
        $client.Dispose()
    }
}

function Test-JenkinsHttpReady {
    param([Parameter(Mandatory)][int]$Port)

    try {
        $response = Invoke-WebRequest -Uri "http://127.0.0.1:${Port}/login" -UseBasicParsing -TimeoutSec 5
        return ($response.StatusCode -eq 200)
    }
    catch {
        return $false
    }
}

function Wait-ServiceAndPort {
    param(
        [Parameter(Mandatory)][string]$ServiceName,
        [Parameter(Mandatory)][int]$Port,
        [int]$MaxAttempts = 120,
        [int]$DelaySeconds = 2
    )

    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        $service = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
        if ($service -and $service.Status -eq 'Running' -and (Test-LocalTcpPort -Port $Port) -and (Test-JenkinsHttpReady -Port $Port)) {
            Write-Output "$ServiceName service is active and listening on port $Port"
            return
        }
        Start-Sleep -Seconds $DelaySeconds
    }

    $errLog = Join-Path $JenkinsInstallDir 'jenkins.err.log'
    if (Test-Path $errLog) {
        Get-Content -Path $errLog -Tail 50 | Write-Output
    }
    throw "$ServiceName did not become ready on port $Port"
}

Write-Output 'Starting Jenkins installation'
New-Item -ItemType Directory -Force -Path $WorkDir, $ExtractDir | Out-Null

Write-Output 'Downloading latest Jenkins stable MSI'
Invoke-DownloadWithRetry -Uri $JenkinsMsiUrl -OutFile $MsiPath

Write-Output 'Extracting Jenkins MSI to inspect Java requirements'
Invoke-Msiexec "/a `"$MsiPath`" /qn TARGETDIR=`"$ExtractDir`""

$warFile = Get-ChildItem -Path $ExtractDir -Filter 'jenkins.war' -Recurse | Select-Object -First 1
if (-not $warFile) {
    throw 'jenkins.war not found inside MSI archive'
}

$manifest = Get-WarManifest -WarPath $warFile.FullName
$jdkVersion = Get-ManifestJavaVersion -Manifest $manifest
Write-Output "Detected required Java version: $jdkVersion"

$jdkMsiPath = Join-Path $WorkDir "temurin-$jdkVersion.msi"
$adoptiumUrl = "https://api.adoptium.net/v3/installer/latest/$jdkVersion/ga/windows/x64/jre/hotspot/normal/eclipse"

Write-Output "Downloading Temurin JRE $jdkVersion"
Invoke-DownloadWithRetry -Uri $adoptiumUrl -OutFile $jdkMsiPath

$jreFeatures = 'FeatureMain,FeatureEnvironment,FeatureJarFileRunWith,FeatureJavaHome'
Invoke-Msiexec "/i `"$jdkMsiPath`" ADDLOCAL=$jreFeatures /qn /norestart"
Update-SessionEnvironment

$javaExe = Get-ChildItem -Path 'C:\Program Files\Eclipse Adoptium' -Filter 'java.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $javaExe -and $env:JAVA_HOME) {
    $candidate = Join-Path $env:JAVA_HOME 'bin\java.exe'
    if (Test-Path $candidate) {
        $javaExe = Get-Item $candidate
    }
}
if (-not $javaExe) {
    throw "java.exe not found after Temurin JRE $jdkVersion installation"
}

$javaHome = Split-Path -Parent (Split-Path -Parent $javaExe.FullName)
Write-Output "Installed JAVA_HOME: $javaHome"
& $javaExe.FullName -version

Write-Output 'Installing Jenkins'
Invoke-Msiexec "/i `"$MsiPath`" /qn /norestart INSTALLDIR=`"$JenkinsInstallDir`" JAVA_HOME=`"$javaHome`""

if (Test-Path $JenkinsXmlPath) {
    $xml = Get-Content -Path $JenkinsXmlPath -Raw
    $xml = $xml -replace '<executable>.*?</executable>', "<executable>$($javaExe.FullName)</executable>"
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($JenkinsXmlPath, $xml, $utf8NoBom)
}

Get-NetFirewallRule -DisplayName "Jenkins HTTP $JenkinsPort" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName "Jenkins HTTP $JenkinsPort" -Direction Inbound -Protocol TCP -LocalPort $JenkinsPort -Action Allow -Profile Any | Out-Null

Set-Service -Name $JenkinsServiceName -StartupType Automatic
Restart-Service -Name $JenkinsServiceName
Wait-ServiceAndPort -ServiceName $JenkinsServiceName -Port $JenkinsPort

Remove-Item -Path $WorkDir -Recurse -Force -ErrorAction SilentlyContinue
Write-Output 'Jenkins installation completed successfully'