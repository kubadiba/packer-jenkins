$ErrorActionPreference = 'Stop'

$ec2LaunchV2 = 'C:\Program Files\Amazon\EC2Launch\EC2Launch.exe'
$ec2LaunchV1Init = 'C:\ProgramData\Amazon\EC2-Windows\Launch\Scripts\InitializeInstance.ps1'
$ec2LaunchV1Sysprep = 'C:\ProgramData\Amazon\EC2-Windows\Launch\Scripts\SysprepInstance.ps1'
$ec2Config = 'C:\Program Files\Amazon\Ec2ConfigService\Ec2Config.exe'

if (Test-Path $ec2LaunchV2) {
    $cmd = "Start-Sleep -Seconds 5; & '$ec2LaunchV2' sysprep --shutdown"
} elseif (Test-Path $ec2LaunchV1Sysprep) {
    if (Test-Path $ec2LaunchV1Init) {
        & $ec2LaunchV1Init -Schedule
    }
    $cmd = "Start-Sleep -Seconds 5; & '$ec2LaunchV1Sysprep'"
} elseif (Test-Path $ec2Config) {
    $cmd = "Start-Sleep -Seconds 5; & '$ec2Config' -sysprep"
} else {
    $cmd = "Start-Sleep -Seconds 5; & 'C:\Windows\System32\Sysprep\sysprep.exe' /generalize /oobe /shutdown /quiet"
}

Start-Process -FilePath 'powershell.exe' `
    -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', $cmd) `
    -WindowStyle Hidden

Write-Output 'Scheduled Sysprep shutdown in 5 seconds'