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

source "amazon-ebs" "rocky" {
  ami_name      = "webissues-rocky-{{timestamp}}"
  instance_type = "t3.micro"
  region        = var.aws_region
  ssh_username  = "rocky"

  source_ami_filter {
    filters = {
      name                = "Rocky-9-EC2-Base-*x86_64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    most_recent = true
    owners      = ["792107900819"]
  }

  tags = {
    Name = "webissues-rocky"
    OS   = "Rocky"
  }
}

build {
  name    = "webissues-rocky"
  sources = ["source.amazon-ebs.rocky"]

  provisioner "shell" {
    script          = "${path.root}/scripts/install-webissues.sh"
    execute_command = "sudo -E bash '{{.Path}}'"
  }

  post-processor "manifest" {
    output     = "manifest-rocky.json"
    strip_path = true
  }
}