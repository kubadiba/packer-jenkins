packer {
  required_plugins {
    amazon = {
      version = ">= 1.3.0"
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

variable "instance_type" {
  type    = string
  default = "t3.small"
}

source "amazon-ebs" "debian" {
  ami_name      = "jenkins-debian-12-{{timestamp}}"
  instance_type = var.instance_type
  access_key    = var.aws_access_key
  secret_key    = var.aws_secret_key
  region        = var.region
  ssh_username  = "admin"

  source_ami_filter {
    filters = {
      name                = "debian-12-amd64-*"
      architecture        = "x86_64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    most_recent = true
    owners      = ["136693071363"]
  }

  tags = {
    Name    = "jenkins-debian-12"
    Service = "jenkins"
    OS      = "debian"
  }
}

build {
  sources = ["source.amazon-ebs.debian"]

  provisioner "shell" {
    script = "${path.root}/scripts/install-jenkins.sh"
  }

  post-processor "manifest" {
    output     = "manifest.json"
    strip_path = true
  }
}