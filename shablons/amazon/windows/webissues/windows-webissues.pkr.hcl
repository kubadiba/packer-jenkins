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

source "amazon-ebs" "windows_webissues" {
  access_key            = var.aws_access_key
  secret_key            = var.aws_secret_key
  region                = var.region
  instance_type         = "t3.small"
  ami_name              = "webissues-windows"
  force_deregister      = true
  force_delete_snapshot = true

  communicator   = "winrm"
  winrm_username = "Administrator"
  winrm_port     = 5985
  winrm_use_ssl  = false
  winrm_timeout  = "30m"

  user_data = <<-EOF
    <powershell>
    Enable-PSRemoting -Force -SkipNetworkProfileCheck
    winrm set winrm/config/service '@{AllowUnencrypted="true"}'
    winrm set winrm/config/service/auth '@{Basic="true"}'
    Set-NetFirewallRule -Name "WINRM-HTTP-In-TCP" -RemoteAddress Any -ErrorAction SilentlyContinue
    netsh advfirewall firewall add rule name="WinRM-HTTP" dir=in localport=5985 protocol=TCP profile=any action=allow
    Set-Service -Name WinRM -StartupType Automatic
    Restart-Service -Name WinRM -Force
    </powershell>
  EOF

  source_ami_filter {
    filters = {
      name                = "Windows_Server-2022-English-Full-Base-*"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    owners      = ["amazon"]
    most_recent = true
  }

  tags = {
    Name        = "webissues-windows"
    Environment = "automated-build"
  }
}

build {
  sources = ["source.amazon-ebs.windows_webissues"]

  provisioner "powershell" {
    scripts = [
      "${path.root}/scripts/install-webissues.ps1",
      "${path.root}/scripts/configure-webissues.ps1"
    ]
  }

  provisioner "powershell" {
    inline = [
      "Get-ChildItem 'C:\\Windows\\Temp', 'C:\\Users\\Administrator\\AppData\\Local\\Temp' -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue",
      "& 'C:\\Program Files\\Amazon\\EC2Launch\\ec2launch.exe' reset --block",
      "& 'C:\\Program Files\\Amazon\\EC2Launch\\ec2launch.exe' sysprep --block"
    ]
  }

  post-processor "manifest" {
    output = "manifest.json"
  }
}