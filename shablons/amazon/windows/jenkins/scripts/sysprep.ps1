$ErrorActionPreference = 'Stop'

$ec2LaunchV2 = 'C:\Program Files\Amazon\EC2Launch\EC2Launch.exe'
$ec2LaunchV1Init = 'C:\ProgramData\Amazon\EC2-Windows\Launch\Scripts\InitializeInstance.ps1'
$ec2LaunchV1Sysprep = 'C:\ProgramData\Amazon\EC2-Windows\Launch\Scripts\SysprepInstance.ps1'

if (Test-Path $ec2LaunchV2) {
    & $ec2LaunchV2 sysprep --shutdown
} elseif (Test-Path $ec2LaunchV1Sysprep) {
    if (Test-Path $ec2LaunchV1Init) {
        & $ec2LaunchV1Init -Schedule
    }
    & $ec2LaunchV1Sysprep
} else {
    & 'C:\Windows\System32\Sysprep\sysprep.exe' /generalize /oobe /shutdown /quiet
}