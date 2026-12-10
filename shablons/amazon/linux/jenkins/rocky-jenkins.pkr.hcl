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

source "amazon-ebs" "rocky" {
  ami_name      = "jenkins-rocky-9-{{timestamp}}"
  instance_type = var.instance_type
  region        = var.aws_region
  ssh_username  = "rocky"

  source_ami_filter {
    filters = {
      name                = "Rocky-9-EC2-Base-9.*-*.x86_64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    most_recent = true
    owners      = ["792107900819"]
  }

  tags = {
    Name    = "jenkins-rocky-9"
    Service = "jenkins"
    OS      = "rocky"
  }
}

build {
  sources = ["source.amazon-ebs.rocky"]

  provisioner "shell" {
    script = "${path.root}/scripts/install-jenkins.sh"
  }

  post-processor "manifest" {
    output     = "manifest.json"
    strip_path = true
  }
}