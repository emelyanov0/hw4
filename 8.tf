resource "yandex_vpc_subnet" "backend_subnet" {
  count = 2

  name           = "subnet-${count.index + 2}"
  zone           = ["ru-central1-d", "ru-central1-e"][count.index]
  network_id     = yandex_vpc_network.network.id
  v4_cidr_blocks = ["10.10.${count.index + 1}.0/24"]
}

resource "yandex_vpc_security_group" "lb_security_group" {
  name       = "lb-security-group"
  network_id = yandex_vpc_network.network.id

  ingress {
    protocol       = "TCP"
    port           = 80
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    protocol          = "TCP"
    port              = 30080
    predefined_target = "loadbalancer_healthchecks"
  }

  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "yandex_vpc_security_group" "vm_security_group" {
  name       = "vm-security-group"
  network_id = yandex_vpc_network.network.id

  ingress {
    protocol          = "TCP"
    port              = 8080
    security_group_id = yandex_vpc_security_group.lb_security_group.id
  }

  ingress {
    protocol          = "TCP"
    port              = 22
    security_group_id = yandex_vpc_security_group.security_group.id
  }

  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "yandex_compute_instance" "backend_vm" {
  count = 2

  name        = "compute-vm-${count.index + 2}"
  hostname    = "compute-vm-${count.index + 2}"
  platform_id = "standard-v3"
  zone        = yandex_vpc_subnet.backend_subnet[count.index].zone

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
    subnet_id = yandex_vpc_subnet.backend_subnet[count.index].id
    nat       = false

    security_group_ids = [
      yandex_vpc_security_group.vm_security_group.id
    ]
  }

  metadata = {
    user-data = templatefile("${path.module}/cloud-init.yaml", {
      ssh_key = trimspace(file("${path.module}/backend_key.pub"))
      vm_name = "compute-vm-${count.index + 2}"
    })
  }
}

output "backend_ips" {
  value = yandex_compute_instance.backend_vm[*].network_interface[0].ip_address
}

resource "yandex_alb_target_group" "target_group" {
  name = "target-group"

  target {
    subnet_id  = yandex_vpc_subnet.backend_subnet[0].id
    ip_address = yandex_compute_instance.backend_vm[0].network_interface[0].ip_address
  }

  target {
    subnet_id  = yandex_vpc_subnet.backend_subnet[1].id
    ip_address = yandex_compute_instance.backend_vm[1].network_interface[0].ip_address
  }
}

resource "yandex_alb_backend_group" "backend_group" {
  name = "backend-group"

  http_backend {
    name             = "backend"
    weight           = 1
    port             = 8080
    target_group_ids = [yandex_alb_target_group.target_group.id]

    load_balancing_config {
      mode                           = "ROUND_ROBIN"
      panic_threshold                = 0
      locality_aware_routing_percent = 0
      strict_locality                = false
    }

    healthcheck {
      timeout             = "2s"
      interval            = "5s"
      healthcheck_port    = 8080
      healthy_threshold   = 2
      unhealthy_threshold = 2

      http_healthcheck {
        path = "/"
      }
    }
  }
}

resource "yandex_alb_http_router" "http_router" {
  name = "http-router"
}

resource "yandex_alb_virtual_host" "virtual_host" {
  name           = "virtual-host"
  http_router_id = yandex_alb_http_router.http_router.id

  route {
    name = "api-route"

    http_route {
      http_match {
        path {
          exact = "/api"
        }
      }

      http_route_action {
        backend_group_id = yandex_alb_backend_group.api_backend_group.id
        timeout          = "40s"
      }
    }
  }

  route {
    name = "route"

    http_route {
      http_route_action {
        backend_group_id = yandex_alb_backend_group.backend_group.id
      }
    }
  }
}

resource "yandex_alb_load_balancer" "load_balancer" {
  name       = "load-balancer"
  network_id = yandex_vpc_network.network.id

  security_group_ids = [
    yandex_vpc_security_group.lb_security_group.id
  ]

  allocation_policy {
    location {
      zone_id   = yandex_vpc_subnet.backend_subnet[0].zone
      subnet_id = yandex_vpc_subnet.backend_subnet[0].id
    }
  }

  listener {
    name = "listener"

    endpoint {
      address {
        external_ipv4_address {}
      }

      ports = [80]
    }

    http {
      handler {
        http_router_id = yandex_alb_http_router.http_router.id
      }
    }
  }

  depends_on = [yandex_alb_virtual_host.virtual_host]
}
