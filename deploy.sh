#!/bin/bash
set -e

APP_NAME="ozdemir-admin"
BLUE_PORT=3001
GREEN_PORT=3011
UPSTREAM_FILE="/etc/nginx/upstreams/${APP_NAME}.conf"

cd /opt/${APP_NAME}

echo "=== 1. Git Fetch & Reset ==="
git fetch origin main
git reset --hard origin/main

echo "=== 2. Building New Docker Image (Zero-Downtime) ==="
docker build \
  --build-arg NEXT_PUBLIC_API_URL=https://ozdemirapi.gokdemirtech.com/api \
  -t ${APP_NAME}:latest .

if grep -q ":${BLUE_PORT}" "${UPSTREAM_FILE}" 2>/dev/null; then
  ACTIVE_COLOR="blue"
  ACTIVE_PORT=${BLUE_PORT}
  TARGET_COLOR="green"
  TARGET_PORT=${GREEN_PORT}
else
  ACTIVE_COLOR="green"
  ACTIVE_PORT=${GREEN_PORT}
  TARGET_COLOR="blue"
  TARGET_PORT=${BLUE_PORT}
fi

echo "=== 3. Starting New Container (${APP_NAME}-${TARGET_COLOR} on port ${TARGET_PORT}) ==="
docker rm -f ${APP_NAME}-${TARGET_COLOR} 2>/dev/null || true
docker run -d \
  --name ${APP_NAME}-${TARGET_COLOR} \
  --restart always \
  -p 127.0.0.1:${TARGET_PORT}:3000 \
  -e NEXT_PUBLIC_API_URL=https://ozdemirapi.gokdemirtech.com/api \
  ${APP_NAME}:latest

echo "=== 4. Waiting for Health Check on 127.0.0.1:${TARGET_PORT} ==="
HEALTHY=0
for i in {1..30}; do
  if curl -sf -o /dev/null -w "%{http_code}" http://127.0.0.1:${TARGET_PORT}/login | grep -qE "200|307|308"; then
    HEALTHY=1
    echo "Container is healthy!"
    break
  fi
  sleep 1
done

if [ "${HEALTHY}" -ne 1 ]; then
  echo "ERROR: New container failed health check! Rolling back..."
  docker logs ${APP_NAME}-${TARGET_COLOR} --tail 50
  docker rm -f ${APP_NAME}-${TARGET_COLOR} || true
  exit 1
fi

echo "=== 5. Switching Nginx Traffic to ${TARGET_PORT} (Zero-Downtime Reload) ==="
echo "server 127.0.0.1:${TARGET_PORT};" | sudo tee "${UPSTREAM_FILE}" >/dev/null
sudo nginx -t && sudo systemctl reload nginx

echo "=== 6. Stopping Old Container (${APP_NAME}-${ACTIVE_COLOR}) ==="
docker rm -f ${APP_NAME}-${ACTIVE_COLOR} 2>/dev/null || true
docker image prune -f >/dev/null 2>&1 || true

echo "=== Zero-Downtime Deploy Completed (${APP_NAME} -> ${TARGET_PORT}) ==="
