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
  default = "t3.small"
}

source "amazon-ebs" "suse" {
  ami_name      = "jenkins-sles-15-{{timestamp}}"
  instance_type = var.instance_type
  region        = var.aws_region
  ssh_username  = "ec2-user"

  source_ami_filter {
    filters = {
      name                = "suse-sles-15-sp*-v*-hvm-ssd-x86_64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    most_recent = true
    owners      = ["013907871322"]
  }

  tags = {
    Name    = "jenkins-sles-15"
    Service = "jenkins"
    OS      = "suse"
  }
}

build {
  sources = ["source.amazon-ebs.suse"]

  provisioner "shell" {
    script = "${path.root}/scripts/install-jenkins.sh"
  }

  post-processor "manifest" {
    output     = "manifest.json"
    strip_path = true
  }
}