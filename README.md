ДЗ 4. Емельянов Иван Сергеевич 10 баллов и +3 за Terraform
[Скриншоты и видео](https://disk.360.yandex.ru/d/cWCyEhs9Sae-UQ)

- **4.** Вход в консоль (01)
- **6.** VPC, подсеть `10.10.0.0/24`, `compute-vm-1` с внутренним IP `10.10.0.17` и внешним IP на момент проверки `62.84.125.31`. SSH, `hostname` и `ip -brief address` (02–08)
- **8.** Клиент, ALB, `compute-vm-2` / `compute-vm-3`. Обе ВМ без публичных IP, TCP/8080 открыт только для ALB. Отвечали обе ВМ. После остановки сервиса на третьей ВМ health check исключил её, отвечала вторая. Прямые запросы с первой ВМ на порт 8080 завершились тайм-аутом (10–22)
- **10.** ALB `/api`, прокси, Cloud Functions, авторизованная очередь, прерываемые ВМ, Object Storage. После нагрузки группа автоматически выросла с 1 до 3 ВМ и вернулась к 1 (видео, 35–36). Сохранены результаты от трёх обработчиков. После сбоя задача выполнена со второй попытки (`recovery-result.json`, 37)

Для воспроизведения нужны настроенный профиль `yc` с правами на ресурсы и IAM, Terraform с провайдером Yandex 0.261.0, три `.tf`-файла, `cloud-init.yaml`, `worker.sh`, `worker.py`, `api.zip` и `proxy.sh` в одной папке. Скопируйте свой публичный SSH-ключ в `backend_key.pub`. В `TF_VAR_ssh_key_path` укажите путь к публичному ключу для первой ВМ (по умолчанию `~/.ssh/hw4_key.pub`), в `TF_VAR_ssh_cidr` — CIDR источника SSH. Задайте `YC_CLOUD_ID` и `YC_FOLDER_ID` из того же профиля.

```bash
export YC_TOKEN="$(yc iam create-token)"
terraform init
terraform plan
terraform apply
```

После `apply` получите `http_invoke_url` командой `yc serverless function get api`. Скопируйте `proxy.sh` на `ubuntu@$(terraform output -raw external_ip)` и выполните на ВМ `bash proxy.sh <http_invoke_url>`, подставив URL функции. После запуска прокси отправьте `POST /api` с JSON `{"duration":60}` на адрес ALB. Результат появится в бакете `hw4-results-<folder_id>` под ключом `<task_id>.json`. После проверки сохраните результаты, очистите созданный бакет, обновите `YC_TOKEN` и выполните `terraform destroy` с теми же параметрами.