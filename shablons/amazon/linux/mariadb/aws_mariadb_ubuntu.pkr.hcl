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

source "amazon-ebs" "mariadb" {
  access_key            = var.aws_access_key
  secret_key            = var.aws_secret_key
  region                = var.region
  instance_type         = "t3.small"
  ssh_username          = "ubuntu"
  ami_name              = "mariadb-ubuntu"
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
  sources = ["source.amazon-ebs.mariadb"]

  provisioner "shell" {
    script = "${path.root}/install-mariadb.sh"
  }

  provisioner "file" {
    source      = "${path.root}/init-mariadb-creds.sh"
    destination = "/tmp/init-mariadb-creds.sh"
  }

  provisioner "shell" {
    inline = [
      "sudo cloud-init clean --logs",
      "sudo mkdir -p /var/lib/cloud/scripts/per-instance",
      "sudo install -o root -g root -m 0755 /tmp/init-mariadb-creds.sh /var/lib/cloud/scripts/per-instance/init-mariadb-creds.sh",
      "sudo rm -f /tmp/init-mariadb-creds.sh"
    ]
  }

  provisioner "shell" {
    inline = [
      "mariadb --version",
      "systemctl is-enabled mariadb",
      "test -x /var/lib/cloud/scripts/per-instance/init-mariadb-creds.sh",
      "ls -al /var/lib/cloud/scripts/per-instance"
    ]
  }

  provisioner "shell" {
    inline = [
      "sudo apt-get clean",
      "rm -f ~/.bash_history",
      "sudo rm -f /root/.bash_history"
    ]
  }

  post-processor "manifest" {
    output = "manifest.json"
  }
}
