#!/bin/bash
set -e

apt-get update
apt-get install -y python3-venv curl jq

mkdir -p /opt/worker

python3 -m venv /opt/worker/venv
/opt/worker/venv/bin/pip install boto3

echo '${worker_code}' | base64 -d > /opt/worker/worker.py

cat > /opt/worker/start.sh <<'EOF'
#!/bin/bash
set -euo pipefail

TOKEN=$(curl -fsS --noproxy '*' \
  -H "Metadata-Flavor: Google" \
  http://169.254.169.254/computeMetadata/v1/instance/service-accounts/default/token \
  | jq -er '.access_token')

SECRET=$(curl -fsS \
  -H "Authorization: Bearer $TOKEN" \
  "https://payload.lockbox.api.cloud.yandex.net/lockbox/v1/secrets/${secret_id}/payload")

export AWS_ACCESS_KEY_ID=$(echo "$SECRET" | jq -er '.entries[] | select(.key=="key_id") | .textValue')
export AWS_SECRET_ACCESS_KEY=$(echo "$SECRET" | jq -er '.entries[] | select(.key=="key") | .textValue')

export QUEUE_URL="${queue_url}"
export BUCKET_NAME="${bucket_name}"

exec /opt/worker/venv/bin/python /opt/worker/worker.py
EOF

chmod 700 /opt/worker/start.sh

cat > /etc/systemd/system/worker.service <<'EOF'
[Unit]
Description=Task worker
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/opt/worker/start.sh
Restart=always
RestartSec=5
StandardOutput=journal+console
StandardError=journal+console

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now worker

