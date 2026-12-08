resource "yandex_iam_service_account" "service_account" {
  name      = "service-account"
  folder_id = yandex_vpc_network.network.folder_id
}

resource "yandex_resourcemanager_folder_iam_member" "queue_role" {
  folder_id = yandex_vpc_network.network.folder_id
  role      = "ymq.admin"
  member    = "serviceAccount:${yandex_iam_service_account.service_account.id}"
}

resource "yandex_resourcemanager_folder_iam_member" "storage_role" {
  folder_id = yandex_vpc_network.network.folder_id
  role      = "storage.admin"
  member    = "serviceAccount:${yandex_iam_service_account.service_account.id}"
}

resource "yandex_iam_service_account_static_access_key" "access_key" {
  service_account_id = yandex_iam_service_account.service_account.id
}

resource "yandex_message_queue" "queue" {
  name                       = "queue"
  visibility_timeout_seconds = 120
  receive_wait_time_seconds  = 20
  message_retention_seconds  = 86400

  access_key = yandex_iam_service_account_static_access_key.access_key.access_key
  secret_key = yandex_iam_service_account_static_access_key.access_key.secret_key

  depends_on = [
    yandex_resourcemanager_folder_iam_member.queue_role
  ]
}

resource "yandex_storage_bucket" "results" {
  bucket = "hw4-results-${yandex_vpc_network.network.folder_id}"

  access_key = yandex_iam_service_account_static_access_key.access_key.access_key
  secret_key = yandex_iam_service_account_static_access_key.access_key.secret_key

  force_destroy = false

  depends_on = [
    yandex_resourcemanager_folder_iam_member.storage_role
  ]
}

resource "yandex_iam_service_account" "api_account" {
  name      = "api-account"
  folder_id = yandex_vpc_network.network.folder_id
}

resource "yandex_resourcemanager_folder_iam_member" "api_role" {
  folder_id = yandex_vpc_network.network.folder_id
  role      = "ymq.writer"
  member    = "serviceAccount:${yandex_iam_service_account.api_account.id}"
}

resource "yandex_iam_service_account_static_access_key" "api_key" {
  service_account_id = yandex_iam_service_account.api_account.id
}

resource "yandex_function" "api" {
  name              = "api"
  runtime           = "python312"
  entrypoint        = "main.handler"
  memory            = 256
  execution_timeout = "30"
  user_hash         = filesha256("${path.module}/api.zip")

  environment = {
    ACCESS_KEY = yandex_iam_service_account_static_access_key.api_key.access_key
    SECRET_KEY = yandex_iam_service_account_static_access_key.api_key.secret_key
    QUEUE_URL  = yandex_message_queue.queue.id
  }

  content {
    zip_filename = "${path.module}/api.zip"
  }

  depends_on = [
    yandex_resourcemanager_folder_iam_member.api_role
  ]
}

resource "yandex_iam_service_account" "proxy_account" {
  name      = "proxy-account"
  folder_id = yandex_vpc_network.network.folder_id
}

resource "yandex_function_iam_member" "proxy_role" {
  function_id = yandex_function.api.id
  role        = "functions.functionInvoker"
  member      = "serviceAccount:${yandex_iam_service_account.proxy_account.id}"
}

resource "yandex_alb_target_group" "api_target_group" {
  name = "api-target-group"

  target {
    subnet_id  = yandex_vpc_subnet.subnet.id
    ip_address = yandex_compute_instance.virtual_machine.network_interface[0].ip_address
  }
}

resource "yandex_alb_backend_group" "api_backend_group" {
  name = "api-backend-group"

  http_backend {
    name             = "api-backend"
    port             = 8080
    target_group_ids = [yandex_alb_target_group.api_target_group.id]

    healthcheck {
      timeout          = "2s"
      interval         = "5s"
      healthcheck_port = 8080

      http_healthcheck {
        path = "/health"
      }
    }
  }
}

resource "yandex_iam_service_account" "worker_account" {
  name = "worker-account"
}

resource "yandex_iam_service_account" "group_account" {
  name = "group-account"
}

resource "yandex_resourcemanager_folder_iam_member" "worker_queue_role" {
  folder_id = yandex_iam_service_account.service_account.folder_id
  role      = "ymq.reader"
  member    = "serviceAccount:${yandex_iam_service_account.worker_account.id}"
}

resource "yandex_resourcemanager_folder_iam_member" "worker_storage_role" {
  folder_id = yandex_iam_service_account.service_account.folder_id
  role      = "storage.uploader"
  member    = "serviceAccount:${yandex_iam_service_account.worker_account.id}"
}

resource "yandex_lockbox_secret" "worker_secret" {
  name = "worker-secret"
}

resource "yandex_iam_service_account_static_access_key" "worker_key" {
  service_account_id = yandex_iam_service_account.worker_account.id

  output_to_lockbox {
    secret_id            = yandex_lockbox_secret.worker_secret.id
    entry_for_access_key = "key_id"
    entry_for_secret_key = "key"
  }
}

resource "yandex_lockbox_secret_iam_member" "worker_secret_role" {
  secret_id = yandex_lockbox_secret.worker_secret.id
  role      = "lockbox.payloadViewer"
  member    = "serviceAccount:${yandex_iam_service_account.worker_account.id}"
}

resource "yandex_resourcemanager_folder_iam_member" "group_compute_role" {
  folder_id = yandex_iam_service_account.service_account.folder_id
  role      = "compute.editor"
  member    = "serviceAccount:${yandex_iam_service_account.group_account.id}"
}

resource "yandex_resourcemanager_folder_iam_member" "group_monitoring_role" {
  folder_id = yandex_iam_service_account.service_account.folder_id
  role      = "monitoring.viewer"
  member    = "serviceAccount:${yandex_iam_service_account.group_account.id}"
}

resource "yandex_iam_service_account_iam_member" "group_worker_role" {
  service_account_id = yandex_iam_service_account.worker_account.id
  role               = "iam.serviceAccounts.user"
  member             = "serviceAccount:${yandex_iam_service_account.group_account.id}"
}

resource "yandex_vpc_gateway" "worker_gateway" {
  name = "worker-gateway"

  shared_egress_gateway {}
}

resource "yandex_vpc_route_table" "worker_route_table" {
  name       = "worker-route-table"
  network_id = yandex_vpc_network.network.id

  static_route {
    destination_prefix = "0.0.0.0/0"
    gateway_id         = yandex_vpc_gateway.worker_gateway.id
  }
}

resource "yandex_vpc_subnet" "worker_subnet" {
  name           = "worker-subnet"
  zone           = "ru-central1-d"
  network_id     = yandex_vpc_network.network.id
  v4_cidr_blocks = ["10.10.3.0/24"]
  route_table_id = yandex_vpc_route_table.worker_route_table.id
}

resource "yandex_vpc_security_group" "worker_security_group" {
  name       = "worker-security-group"
  network_id = yandex_vpc_network.network.id

  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

data "yandex_compute_image" "worker_image" {
  family = "ubuntu-2404-lts"
}

resource "yandex_compute_instance_group" "worker_group" {
  name               = "worker-group"
  service_account_id = yandex_iam_service_account.group_account.id

  instance_template {
    platform_id        = "standard-v3"
    service_account_id = yandex_iam_service_account.worker_account.id

    resources {
      cores         = 2
      core_fraction = 20
      memory        = 2
    }

    boot_disk {
      mode = "READ_WRITE"

      initialize_params {
        image_id = data.yandex_compute_image.worker_image.id
        type     = "network-ssd"
        size     = 10
      }
    }

    network_interface {
      network_id         = yandex_vpc_network.network.id
      subnet_ids         = [yandex_vpc_subnet.worker_subnet.id]
      security_group_ids = [yandex_vpc_security_group.worker_security_group.id]
      nat                = false
    }

    scheduling_policy {
      preemptible = true
    }

    metadata = {
      user-data = templatefile("${path.module}/worker.sh", {
        worker_code = filebase64("${path.module}/worker.py")
        secret_id   = yandex_lockbox_secret.worker_secret.id
        queue_url   = yandex_message_queue.queue.id
        bucket_name = yandex_storage_bucket.results.bucket
      })
    }
  }

  allocation_policy {
    zones = ["ru-central1-d"]
  }

  deploy_policy {
    max_unavailable  = 1
    max_expansion    = 0
    max_creating     = 3
    max_deleting     = 2
    startup_duration = 120
  }

  scale_policy {
    auto_scale {
      auto_scale_type        = "REGIONAL"
      initial_size           = 1
      min_zone_size          = 1
      max_size               = 3
      measurement_duration   = 60
      warmup_duration        = 60
      stabilization_duration = 300

      custom_rule {
        rule_type   = "WORKLOAD"
        metric_type = "GAUGE"
        metric_name = "queue.messages.stored_count"
        service     = "message-queue"
        target      = 5

        labels = {
          queue = yandex_message_queue.queue.name
        }
      }
    }
  }

  depends_on = [
    yandex_resourcemanager_folder_iam_member.worker_queue_role,
    yandex_resourcemanager_folder_iam_member.worker_storage_role,
    yandex_lockbox_secret_iam_member.worker_secret_role,
    yandex_iam_service_account_static_access_key.worker_key,
    yandex_resourcemanager_folder_iam_member.group_compute_role,
    yandex_resourcemanager_folder_iam_member.group_monitoring_role,
    yandex_iam_service_account_iam_member.group_worker_role
  ]
}

