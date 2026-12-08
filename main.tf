terraform {
  required_providers {
    yandex = {
      source = "yandex-cloud/yandex"
    }
  }
  required_version = ">= 0.13"
}

provider "yandex" {
  zone = "ru-central1-a"
}

variable "ssh_cidr" {
  type = string
}

variable "ssh_key_path" {
  type    = string
  default = "~/.ssh/hw4_key.pub"
}

resource "yandex_vpc_network" "network" {
  name = "network"
}

resource "yandex_vpc_subnet" "subnet" {
  name           = "subnet"
  zone           = "ru-central1-a"
  network_id     = yandex_vpc_network.network.id
  v4_cidr_blocks = ["10.10.0.0/24"]
}

resource "yandex_vpc_security_group" "security_group" {
  name       = "security-group"
  network_id = yandex_vpc_network.network.id

  ingress {
    protocol       = "TCP"
    port           = 22
    v4_cidr_blocks = [var.ssh_cidr]
  }

  ingress {
    protocol          = "TCP"
    port              = 8080
    security_group_id = yandex_vpc_security_group.lb_security_group.id
  }

  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

data "yandex_compute_image" "ubuntu" {
  family = "ubuntu-2404-lts"
}

resource "yandex_compute_instance" "virtual_machine" {
  name                      = "compute-vm-1"
  hostname                  = "compute-vm-1"
  platform_id               = "standard-v3"
  zone                      = "ru-central1-a"
  service_account_id        = yandex_iam_service_account.proxy_account.id
  allow_stopping_for_update = true

  resources {
    cores         = 2
    memory        = 2
    core_fraction = 20
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      type     = "network-hdd"
      size     = 20
    }
  }

  network_interface {
    subnet_id = yandex_vpc_subnet.subnet.id
    nat       = true

    security_group_ids = [
      yandex_vpc_security_group.security_group.id
    ]
  }

  metadata = {
    ssh-keys = "ubuntu:${file(pathexpand(var.ssh_key_path))}"
  }
}

output "internal_ip" {
  value = yandex_compute_instance.virtual_machine.network_interface[0].ip_address
}

output "external_ip" {
  value = yandex_compute_instance.virtual_machine.network_interface[0].nat_ip_address
}

