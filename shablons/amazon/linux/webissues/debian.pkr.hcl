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

source "amazon-ebs" "debian" {
  ami_name      = "webissues-debian-{{timestamp}}"
  instance_type = "t3.micro"
  region        = var.aws_region
  ssh_username  = "admin"

  source_ami_filter {
    filters = {
      name                = "debian-12-amd64-*"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    most_recent = true
    owners      = ["136693071363"]
  }

  tags = {
    Name = "webissues-debian"
    OS   = "Debian"
  }
}

build {
  name    = "webissues-debian"
  sources = ["source.amazon-ebs.debian"]

  provisioner "shell" {
    script          = "${path.root}/scripts/install-webissues.sh"
    execute_command = "sudo -E bash '{{.Path}}'"
  }

  post-processor "manifest" {
    output     = "manifest-debian.json"
    strip_path = true
  }
}