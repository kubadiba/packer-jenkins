$ErrorActionPreference = "Stop"

Install-WindowsFeature -Name Web-Server -IncludeManagementTools
Set-Service -Name W3SVC -StartupType Automatic
Start-Service -Name W3SVC
