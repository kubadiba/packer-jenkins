$ErrorActionPreference = 'Stop'

$ec2LaunchV2 = 'C:\Program Files\Amazon\EC2Launch\EC2Launch.exe'
$ec2LaunchV1Init = 'C:\ProgramData\Amazon\EC2-Windows\Launch\Scripts\InitializeInstance.ps1'
$ec2LaunchV1Sysprep = 'C:\ProgramData\Amazon\EC2-Windows\Launch\Scripts\SysprepInstance.ps1'

if (Test-Path $ec2LaunchV2) {
    & $ec2LaunchV2 sysprep --shutdown
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) {
        throw "EC2Launch sysprep failed with exit code $LASTEXITCODE"
    }
} elseif (Test-Path $ec2LaunchV1Sysprep) {
    if (Test-Path $ec2LaunchV1Init) {
        & $ec2LaunchV1Init -Schedule
    }
    & $ec2LaunchV1Sysprep
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) {
        throw "SysprepInstance.ps1 failed with exit code $LASTEXITCODE"
    }
} else {
    & 'C:\Windows\System32\Sysprep\sysprep.exe' /generalize /oobe /shutdown /quiet
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) {
        throw "sysprep.exe failed with exit code $LASTEXITCODE"
    }
}