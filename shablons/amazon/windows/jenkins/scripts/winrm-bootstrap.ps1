<powershell>
$ErrorActionPreference = 'Stop'

net user Administrator "PackerAdmin!2026"
Import-Module Microsoft.PowerShell.LocalAccounts -ErrorAction SilentlyContinue
if (Get-Command Set-LocalUser -ErrorAction SilentlyContinue) {
    Set-LocalUser -Name "Administrator" -PasswordNeverExpires $true
} else {
    net accounts /maxpwage:unlimited
}

Get-NetConnectionProfile | Set-NetConnectionProfile -NetworkCategory Private -ErrorAction SilentlyContinue

Set-Service -Name WinRM -StartupType Automatic
Start-Service -Name WinRM

Enable-PSRemoting -Force -SkipNetworkProfileCheck
Set-Item -Path WSMan:\localhost\Service\Auth\Basic -Value $true
Set-Item -Path WSMan:\localhost\Service\AllowUnencrypted -Value $true

$httpListeners = Get-ChildItem -Path WSMan:\localhost\Listener | Where-Object { $_.Keys -contains "Transport=HTTP" }
if (-not $httpListeners) {
    New-Item -Path WSMan:\localhost\Listener -Transport HTTP -Address * -Port 5985 -Force | Out-Null
}

Get-NetFirewallRule -DisplayName "WinRM HTTP 5985" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName "WinRM HTTP 5985" -Direction Inbound -Protocol TCP -LocalPort 5985 -Action Allow -Profile Any | Out-Null

Restart-Service -Name WinRM
</powershell>