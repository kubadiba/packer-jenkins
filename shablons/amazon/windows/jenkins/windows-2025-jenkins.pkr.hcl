packer {
  required_plugins {
    amazon = {
      version = ">= 1.3.0"
      source  = "github.com/hashicorp/amazon"
    }
  }
}

variable "aws_region" {
  type    = string
  default = "eu-north-1"
}

variable "instance_type" {
  type    = string
  default = "t3.medium"
}

source "amazon-ebs" "windows_2025" {
  ami_name         = "jenkins-windows-2025-{{timestamp}}"
  instance_type    = var.instance_type
  region           = var.aws_region
  communicator     = "winrm"
  winrm_username   = "Administrator"
  winrm_password   = "PackerAdmin!2026"
  winrm_port       = 5985
  winrm_use_ssl    = false
  winrm_timeout    = "25m"
  user_data_file   = "${path.root}/scripts/winrm-bootstrap.ps1"
  shutdown_command = "powershell -ExecutionPolicy Bypass -File C:\\Windows\\Temp\\sysprep.ps1"

  source_ami_filter {
    filters = {
      name                = "Windows_Server-2025-English-Full-Base-*"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    most_recent = true
    owners      = ["801119661308"]
  }

  tags = {
    Name    = "jenkins-windows-2025"
    Service = "jenkins"
    OS      = "windows-2025"
  }
}

build {
  sources = ["source.amazon-ebs.windows_2025"]

  provisioner "file" {
    source      = "${path.root}/scripts/sysprep.ps1"
    destination = "C:\\Windows\\Temp\\sysprep.ps1"
  }

  provisioner "powershell" {
    script = "${path.root}/scripts/install-jenkins.ps1"
  }

  post-processor "manifest" {
    output     = "manifest.json"
    strip_path = true
  }
}