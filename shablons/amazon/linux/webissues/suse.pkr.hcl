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

source "amazon-ebs" "suse" {
  ami_name      = "webissues-suse-{{timestamp}}"
  instance_type = "t3.micro"
  region        = var.aws_region
  ssh_username  = "ec2-user"

  source_ami_filter {
    filters = {
      name                = "suse-sles-15-sp5-v*-hvm-ssd-x86_64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    most_recent = true
    owners      = ["013907871322"]
  }

  tags = {
    Name = "webissues-suse"
    OS   = "SUSE"
  }
}

build {
  name    = "webissues-suse"
  sources = ["source.amazon-ebs.suse"]

  provisioner "shell" {
    script          = "${path.root}/scripts/install-webissues.sh"
    execute_command = "sudo -E bash '{{.Path}}'"
  }

  post-processor "manifest" {
    output     = "manifest-suse.json"
    strip_path = true
  }
}