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

source "amazon-ebs" "minecraft" {
  access_key            = var.aws_access_key
  secret_key            = var.aws_secret_key
  region                = var.region
  instance_type         = "t3.small"
  ami_name              = "minecraft-java-windows"
  force_deregister      = true
  force_delete_snapshot = true

  communicator   = "winrm"
  winrm_username = "Administrator"
  winrm_use_ssl  = true
  winrm_insecure = true
  winrm_timeout  = "30m"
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
  sources = ["source.amazon-ebs.minecraft"]

  provisioner "powershell" {
    script = "${path.root}/install-minecraft-java.ps1"
  }

  provisioner "powershell" {
    inline = [
      "cmd /c 'C:\\java\\bin\\java.exe -version 2>&1'",
      "Get-Service minecraft | Format-Table Name, Status, StartType",
      "Get-Content 'C:\\minecraft\\server\\server.out' -Tail 5",
      "if (-not (Test-Path 'C:\\minecraft\\server\\server.jar')) { throw 'server.jar missing' }",
      "if (-not (Select-String -Path 'C:\\minecraft\\server\\eula.txt' -Pattern 'eula=true' -Quiet)) { throw 'EULA not accepted' }",
      "if (-not (Test-Path 'C:\\minecraft\\server\\world')) { throw 'world folder missing' }"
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
