$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$JenkinsMsiUrl      = 'https://get.jenkins.io/windows-stable/latest/jenkins.msi'
$JenkinsInstallDir  = 'C:\Program Files\Jenkins'
$JenkinsXmlPath     = Join-Path $JenkinsInstallDir 'jenkins.xml'
$JenkinsServiceName = 'Jenkins'
$JenkinsPort        = 8080

$DefaultJdkVersion = '21'

$WorkDir    = 'C:\Windows\Temp\jenkins-setup'
$ExtractDir = Join-Path $WorkDir 'extracted'
$MsiPath    = Join-Path $WorkDir 'jenkins.msi'


function Invoke-Msiexec {
    param([Parameter(Mandatory)][string]$Arguments)

    $process = Start-Process -FilePath 'msiexec.exe' -ArgumentList $Arguments `
                             -Wait -NoNewWindow -PassThru
    if ($process.ExitCode -notin 0, 3010) {
        throw "msiexec завершився з кодом $($process.ExitCode). Аргументи: $Arguments"
    }
}

function Get-WarManifest {
    param([Parameter(Mandatory)][string]$WarPath)

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($WarPath)
    try {
        $entry  = $zip.GetEntry('META-INF/MANIFEST.MF')
        $reader = New-Object System.IO.StreamReader($entry.Open())
        try     { return $reader.ReadToEnd() }
        finally { $reader.Close() }
    }
    finally {
        $zip.Dispose()
    }
}

function Get-ManifestValue {
    param(
        [Parameter(Mandatory)][string]$Manifest,
        [Parameter(Mandatory)][string]$Key
    )

    foreach ($line in ($Manifest -split "`r?`n")) {
        if ($line -match "^${Key}:\s*(\d+)") {
            return $Matches[1]
        }
    }
    return $null
}

function Get-RequiredJdkVersion {
    param(
        [Parameter(Mandatory)][string]$Manifest,
        [Parameter(Mandatory)][string]$Fallback
    )

    $version = Get-ManifestValue -Manifest $Manifest -Key 'Minimum-Java-Version'
    if (-not $version) {
        $version = Get-ManifestValue -Manifest $Manifest -Key 'Build-Jdk-Spec'
    }
    if (-not $version) {
        $version = $Fallback
    }
    return $version
}

function Wait-ServiceAndPort {
    param(
        [Parameter(Mandatory)][string]$ServiceName,
        [Parameter(Mandatory)][int]$Port,
        [int]$MaxAttempts = 30,
        [int]$DelaySeconds = 2
    )

    for ($attempt = 0; $attempt -lt $MaxAttempts; $attempt++) {
        $service = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue

        if ($service -and $service.Status -eq 'Running') {
            $check = Test-NetConnection -ComputerName '127.0.0.1' -Port $Port `
                                        -WarningAction SilentlyContinue
            if ($check.TcpTestSucceeded) {
                Write-Output "$ServiceName service is running on port $Port"
                return
            }
        }
        Start-Sleep -Seconds $DelaySeconds
    }
}


New-Item -ItemType Directory -Force -Path $WorkDir, $ExtractDir | Out-Null

Write-Output 'Downloading latest Jenkins LTS MSI...'
Invoke-WebRequest -Uri $JenkinsMsiUrl -OutFile $MsiPath -UseBasicParsing

Invoke-Msiexec "/a `"$MsiPath`" /qn TARGETDIR=`"$ExtractDir`""

$warFile = Get-ChildItem -Path $ExtractDir -Filter 'jenkins.war' -Recurse |
           Select-Object -First 1
if (-not $warFile) {
    throw 'jenkins.war not found inside MSI archive'
}

$manifest   = Get-WarManifest -WarPath $warFile.FullName
$jdkVersion = Get-RequiredJdkVersion -Manifest $manifest -Fallback $DefaultJdkVersion
Write-Output "Detected required JDK version: $jdkVersion"

$jdkMsiPath  = Join-Path $WorkDir "temurin-$jdkVersion.msi"
$adoptiumUrl = "https://api.adoptium.net/v3/installer/latest/$jdkVersion/ga/windows/x64/jre/hotspot/normal/eclipse"

Write-Output "Downloading Temurin JRE $jdkVersion..."
Invoke-WebRequest -Uri $adoptiumUrl -OutFile $jdkMsiPath -UseBasicParsing

$jreFeatures = 'FeatureMain,FeatureEnvironment,FeatureJarFileRunWith,FeatureJavaHome'
Invoke-Msiexec "/i `"$jdkMsiPath`" ADDLOCAL=$jreFeatures /qn /norestart"

$javaExe = Get-ChildItem -Path 'C:\Program Files\Eclipse Adoptium' -Filter 'java.exe' -Recurse |
           Select-Object -First 1
if (-not $javaExe) {
    throw "java.exe not found after Temurin JRE $jdkVersion installation"
}

$javaHome = Split-Path -Parent (Split-Path -Parent $javaExe.FullName)
Write-Output "Installed JAVA_HOME: $javaHome"

Write-Output 'Installing Jenkins service...'
Invoke-Msiexec ("/i `"$MsiPath`" /qn /norestart " +
                "INSTALLDIR=`"$JenkinsInstallDir`" JAVA_HOME=`"$javaHome`"")

if (Test-Path $JenkinsXmlPath) {
    $xml = Get-Content -Path $JenkinsXmlPath -Raw
    $xml = $xml -replace '<executable>.*?</executable>', "<executable>$($javaExe.FullName)</executable>"
    Set-Content -Path $JenkinsXmlPath -Value $xml -Encoding UTF8
}

New-NetFirewallRule -DisplayName "Jenkins HTTP $JenkinsPort" `
                    -Direction Inbound -Protocol TCP -LocalPort $JenkinsPort `
                    -Action Allow | Out-Null

Restart-Service -Name $JenkinsServiceName
Wait-ServiceAndPort -ServiceName $JenkinsServiceName -Port $JenkinsPort

if ((Get-Service -Name $JenkinsServiceName).Status -ne 'Running') {
    throw 'Jenkins service failed to start'
}

Remove-Item -Path $WorkDir -Recurse -Force -ErrorAction SilentlyContinue