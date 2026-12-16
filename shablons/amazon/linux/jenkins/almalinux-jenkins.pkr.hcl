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

source "amazon-ebs" "almalinux" {
  ami_name      = "jenkins-almalinux-9-{{timestamp}}"
  instance_type = var.instance_type
  access_key    = var.aws_access_key
  secret_key    = var.aws_secret_key
  region        = var.region
  ssh_username  = "ec2-user"

  source_ami_filter {
    filters = {
      name                = "AlmaLinux OS 9* x86_64*"
      architecture        = "x86_64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    most_recent = true
    owners      = ["764336703387"]
  }

  tags = {
    Name    = "jenkins-almalinux-9"
    Service = "jenkins"
    OS      = "almalinux"
  }
}

build {
  sources = ["source.amazon-ebs.almalinux"]

  provisioner "shell" {
    script = "${path.root}/scripts/install-jenkins.sh"
  }

  post-processor "manifest" {
    output     = "manifest.json"
    strip_path = true
  }
}