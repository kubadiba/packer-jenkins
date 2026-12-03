packer {
  required_plugins {
    amazon = {
      source  = "github.com/hashicorp/amazon"
      version = ">= 1.3.0"
    }
  }
}

variable "aws_access_key" {
  type      = string
  sensitive = true
}

variable "aws_secret_key" {
  type      = string
  sensitive = true
}

variable "region" {
  type    = string
  default = "eu-north-1"
}

source "amazon-ebs" "mariadb" {
  access_key            = var.aws_access_key
  secret_key            = var.aws_secret_key
  region                = var.region
  instance_type         = "t3.micro"
  ami_name              = "mariadb-windows"
  force_deregister      = true
  force_delete_snapshot = true

  communicator   = "winrm"
  winrm_username = "Administrator"
  winrm_use_ssl  = true
  winrm_insecure = true
  winrm_timeout  = "15m"
  user_data_file = "${path.root}/bootstrap-winrm.ps1"

  source_ami_filter {
    filters = {
      name                = "Windows_Server-2022-English-Full-Base-*"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    owners      = ["amazon"]
    most_recent = true
  }
}

build {
  sources = ["source.amazon-ebs.mariadb"]

  provisioner "powershell" {
    script = "${path.root}/install-mariadb.ps1"
  }

  provisioner "file" {
    source      = "${path.root}/init-mariadb-creds.ps1"
    destination = "C:\\Windows\\Temp\\init-mariadb-creds.ps1"
  }

  provisioner "powershell" {
    inline = [
      "New-Item -ItemType Directory -Path 'C:\\ProgramData\\mariadb-init' -Force | Out-Null",
      "Move-Item 'C:\\Windows\\Temp\\init-mariadb-creds.ps1' 'C:\\ProgramData\\mariadb-init\\init-mariadb-creds.ps1' -Force",
      "$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -File C:\\ProgramData\\mariadb-init\\init-mariadb-creds.ps1'",
      "$trigger = New-ScheduledTaskTrigger -AtStartup",
      "Register-ScheduledTask -TaskName 'InitMariaDBCreds' -Action $action -Trigger $trigger -User 'SYSTEM' -RunLevel Highest -Force | Out-Null"
    ]
  }

  provisioner "powershell" {
    inline = [
      "Get-CimInstance Win32_Service | Where-Object { $_.PathName -like '*mysqld*' } | Format-Table Name, State, StartMode",
      "Get-ScheduledTask -TaskName 'InitMariaDBCreds' | Format-Table TaskName, State",
      "if (-not (Test-Path 'C:\\ProgramData\\mariadb-init\\init-mariadb-creds.ps1')) { throw 'Init script missing' }"
    ]
  }

  provisioner "powershell" {
    inline = [
      "& 'C:\\Program Files\\Amazon\\EC2Launch\\ec2launch.exe' reset --block",
      "& 'C:\\Program Files\\Amazon\\EC2Launch\\ec2launch.exe' sysprep --block"
    ]
  }

  post-processor "manifest" {
    output = "manifest.json"
  }
}
