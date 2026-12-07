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

locals {
  distro        = "ubuntu"
  ami_name      = "minecraft-java-${local.distro}"
  instance_type = "t3.small"
  ssh_username  = "ubuntu"
  ami_filter    = "ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"
  ami_owner     = "099720109477"
}

source "amazon-ebs" "minecraft" {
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
}

build {
  sources = ["source.amazon-ebs.minecraft"]

  provisioner "shell" {
    script = "${path.root}/minecraft-java.sh"
  }

  provisioner "shell" {
    inline = [
      "java -version",
      "systemctl is-enabled minecraft",
      "sudo tail -n 5 /opt/minecraft/server/server.out",
      "sudo test -s /opt/minecraft/server/server.jar",
      "sudo grep -q 'eula=true' /opt/minecraft/server/eula.txt",
      "sudo test -d /opt/minecraft/server/world"
    ]
  }

  provisioner "shell" {
    inline = [
      "rm -f ~/.bash_history",
      "sudo rm -f /root/.bash_history"
    ]
  }

  post-processor "manifest" {
    output = "manifest.json"
  }
}