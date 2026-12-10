$ErrorActionPreference = 'Stop'

$ec2LaunchV2 = 'C:\Program Files\Amazon\EC2Launch\EC2Launch.exe'
$ec2LaunchV1 = 'C:\ProgramData\Amazon\EC2-Windows\Launch\Scripts\SysprepInstance.ps1'

if (Test-Path $ec2LaunchV2) {
    & $ec2LaunchV2 sysprep --shutdown
} elseif (Test-Path $ec2LaunchV1) {
    & 'C:\ProgramData\Amazon\EC2-Windows\Launch\Scripts\InitializeInstance.ps1' -Schedule
    & $ec2LaunchV1 -NoShutdown
    Stop-Computer -Force
} else {
    & 'C:\Windows\System32\Sysprep\sysprep.exe' /generalize /oobe /shutdown /quiet
}