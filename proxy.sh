#!/bin/bash
set -eu

sudo mkdir -p /opt/proxy

sudo tee /opt/proxy/proxy.py > /dev/null <<'PYTHON'
import json
import os
import urllib.request
import urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

url = os.environ["FUNCTION_URL"]

def get_token():
    request = urllib.request.Request(
        "http://169.254.169.254/computeMetadata/v1/instance/service-accounts/default/token",
        headers={"Metadata-Flavor": "Google"}
    )

    with urllib.request.urlopen(request, timeout=5) as response:
        return json.load(response)["access_token"]


class Handler(BaseHTTPRequestHandler):
    def reply(self, code, body, content_type="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def forward(self):
        try:
            length = int(self.headers.get("Content-Length", 0))

            if not 0 <= length <= 4096:
                self.reply(400, b'{"error":"Invalid body size"}')
                return

            body = self.rfile.read(length) if self.command == "POST" else None

            request = urllib.request.Request(
                url,
                data=body,
                method=self.command,
                headers={
                    "Authorization": "Bearer " + get_token(),
                    "Content-Type": "application/json"
                }
            )

            try:
                response = urllib.request.urlopen(request, timeout=35)
            except urllib.error.HTTPError as error:
                response = error

            with response:
                self.reply(
                    response.code,
                    response.read(),
                    response.headers.get("Content-Type", "application/json")
                )

        except (OSError, ValueError, KeyError):
            self.reply(502, b'{"error":"Function unavailable"}')

    def do_GET(self):
        if self.path == "/health":
            self.reply(200, b'{"status":"ok"}')
        else:
            self.forward()

    def do_POST(self):
        self.forward()


ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
PYTHON

sudo tee /etc/systemd/system/proxy.service > /dev/null <<SERVICE
[Unit]
Description=API proxy
After=network-online.target
Wants=network-online.target

[Service]
User=ubuntu
Environment=FUNCTION_URL=$1
ExecStart=/usr/bin/python3 /opt/proxy/proxy.py
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
SERVICE

sudo systemctl daemon-reload
sudo systemctl enable proxy
sudo systemctl restart proxy

