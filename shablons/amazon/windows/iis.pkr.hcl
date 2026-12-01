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

source "amazon-ebs" "iis" {
  access_key            = var.aws_access_key
  secret_key            = var.aws_secret_key
  region                = var.region
  instance_type         = "t3.micro"
  ami_name              = "iis-windows2022"
  force_deregister      = true
  force_delete_snapshot = true

  communicator   = "winrm"
  winrm_username = "Administrator"
  winrm_use_ssl  = true
  winrm_insecure = true
  winrm_timeout  = "20m"

  user_data = <<-EOT
    <powershell>
    winrm quickconfig -q
    Set-Item WSMan:\localhost\Service\Auth\Basic -Value $true
    $cert = New-SelfSignedCertificate -DnsName "packer" -CertStoreLocation Cert:\LocalMachine\My
    New-Item -Path WSMan:\LocalHost\Listener -Transport HTTPS -Address * -CertificateThumbPrint $cert.Thumbprint -Force
    New-NetFirewallRule -DisplayName "WinRM-HTTPS" -Direction Inbound -LocalPort 5986 -Protocol TCP -Action Allow
    </powershell>
  EOT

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
  sources = ["source.amazon-ebs.iis"]

  provisioner "powershell" {
    script = "${path.root}/iis.ps1"
  }

  provisioner "powershell" {
    inline = [
      "if ((Get-Service W3SVC).Status -ne 'Running') { exit 1 }",
      "if ((Get-Service W3SVC).StartType -ne 'Automatic') { exit 1 }",
      "$r = Invoke-WebRequest -Uri 'http://localhost' -UseBasicParsing",
      "if ($r.StatusCode -ne 200) { exit 1 }",
      "Write-Output \"IIS OK: $($r.StatusCode)\""
    ]
  }

  post-processor "manifest" {
    output = "manifest.json"
  }
}
