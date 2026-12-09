packer {
  required_plugins {
    amazon = {
      version = ">= 1.2.8"
      source  = "github.com/hashicorp/amazon"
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

locals {
  distro        = "alma"
  ami_name      = "webissues-${local.distro}"
  instance_type = "t3.small"
  ssh_username  = "ec2-user"
  ami_filter    = "AlmaLinux OS 9.* x86_64"
  ami_owner     = "764336703387"
}

source "amazon-ebs" "webissues" {
  access_key            = var.aws_access_key
  secret_key            = var.aws_secret_key
  region                = var.region
  instance_type         = local.instance_type
  ssh_username          = local.ssh_username
  ami_name              = local.ami_name
  force_deregister      = true
  force_delete_snapshot = true

  source_ami_filter {
    filters = {
      name                = local.ami_filter
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    owners      = [local.ami_owner]
    most_recent = true
  }

  tags = {
    Name = local.ami_name
    OS   = local.distro
  }
}

build {
  name    = local.ami_name
  sources = ["source.amazon-ebs.webissues"]

  provisioner "shell" {
    script          = "${path.root}/scripts/install-webissues.sh"
    execute_command = "sudo -E bash '{{.Path}}'"
  }

  post-processor "manifest" {
    output     = "manifest.json"
    strip_path = true
  }
}