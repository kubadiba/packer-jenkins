packer {
  required_plugins {
    amazon = {
      version = ">= 1.2.8"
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

source "amazon-ebs" "windows_webissues" {
  region        = var.aws_region
  instance_type = var.instance_type
  ami_name      = "webissues-windows-{{timestamp}}"

  source_ami_filter {
    filters = {
      name                = "Windows_Server-2022-English-Full-Base-*"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    owners      = ["801119661308"]
    most_recent = true
  }

  communicator   = "winrm"
  winrm_username = "Administrator"
  winrm_use_ssl  = true
  winrm_insecure = true
  winrm_timeout  = "15m"

  user_data = <<-EOF
    <powershell>
    winrm quickconfig -quiet
    winrm set winrm/config/service '@{AllowUnencrypted="true"}'
    winrm set winrm/config/service/auth '@{Basic="true"}'
    netsh advfirewall firewall add rule name="WinRM-HTTP" dir=in localport=5985 protocol=TCP action=allow
    $Cert = New-SelfSignedCertificate -CertstoreLocation Cert:\LocalMachine\My -DnsName "packer"
    New-Item -Path WSMan:\LocalMachine\Listener -Transport HTTPS -Address * -CertificateThumbPrint $Cert.Thumbprint -Force
    netsh advfirewall firewall add rule name="WinRM-HTTPS" dir=in localport=5986 protocol=TCP action=allow
    </powershell>
  EOF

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
      "C:\\ProgramData\\Amazon\\EC2Launch\\EC2Launch.exe sysprep --shutdown"
    ]
  }
}