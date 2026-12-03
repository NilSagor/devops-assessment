#!/bin/bash
set -euo pipefail
dnf install -y docker
systemctl enable --now docker
usermod -aG docker ec2-user
docker pull ${image}:latest
docker run -d --name app --restart unless-stopped -p 8080:8080 \
  --log-driver=awslogs \
  --log-opt awslogs-group=/${env}-app/app \
  --log-opt awslogs-region=${region} \
  ${image}:latest