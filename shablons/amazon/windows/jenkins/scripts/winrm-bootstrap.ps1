<powershell>
$ErrorActionPreference = 'Stop'

net user Administrator "PackerAdmin!2026"
wmic useraccount where "name='Administrator'" set PasswordExpires=FALSE

winrm quickconfig -quiet
winrm set winrm/config/service '@{AllowUnencrypted="true"}'
winrm set winrm/config/service/auth '@{Basic="true"}'
winrm set winrm/config/listener?Address=*+Transport=HTTP '@{Port="5985"}'

New-NetFirewallRule -DisplayName 'WinRM HTTP 5985' -Direction Inbound -Protocol TCP -LocalPort 5985 -Action Allow | Out-Null
Restart-Service winrm
</powershell>