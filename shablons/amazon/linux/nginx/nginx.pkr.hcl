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

source "amazon-ebs" "nginx" {
  access_key            = var.aws_access_key
  secret_key            = var.aws_secret_key
  region                = var.region
  instance_type         = "t3.micro"
  ssh_username          = "ubuntu"
  ami_name              = "nginx-ubuntu"
  force_deregister      = true
  force_delete_snapshot = true

  source_ami_filter {
    filters = {
      name                = "ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    owners      = ["099720109477"]
    most_recent = true
  }
}

build {
  sources = ["source.amazon-ebs.nginx"]

  provisioner "shell" {
    script = "${path.root}/nginx.sh"
  }

  provisioner "shell" {
    inline = [
      "systemctl is-active nginx",
      "systemctl is-enabled nginx",
      "curl -fsS http://localhost | grep -q 'Welcome to nginx'"
    ]
  }
  post-processor "manifest" {
    output = "manifest.json"
  }
}
