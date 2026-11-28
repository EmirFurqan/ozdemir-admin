#!/bin/bash
set -e

APP_NAME="ozdemir-admin"
BLUE_PORT=3001
GREEN_PORT=3011
HEALTH_PATH="/login"
ENV_ARGS="-e NEXT_PUBLIC_API_URL=https://api.ozdemirmakina.com/api"
UPSTREAM_FILE="/etc/nginx/upstreams/${APP_NAME}.conf"

cd /opt/${APP_NAME}

if [ "$1" == "--prebuilt" ] && [ -f "release/Dockerfile.runtime" ]; then
  echo "=== 1. Hazır paketten hafif Docker imajı oluşturuluyor (~5sn) ==="
  docker build -f release/Dockerfile.runtime -t ${APP_NAME}:latest release
else
  echo "=== 1. Sunucuda tam derleme (yedek yöntem) ==="
  git fetch origin main || true
  git reset --hard origin/main || true
  docker build \
    --build-arg NEXT_PUBLIC_API_URL=https://api.ozdemirmakina.com/api \
    -t ${APP_NAME}:latest .
fi

if grep -q ":${BLUE_PORT};" "${UPSTREAM_FILE}" 2>/dev/null; then
  ACTIVE_COLOR="blue"; TARGET_COLOR="green"; TARGET_PORT=${GREEN_PORT}
else
  ACTIVE_COLOR="green"; TARGET_COLOR="blue"; TARGET_PORT=${BLUE_PORT}
fi

echo "=== 2. Yeni container başlatılıyor (${TARGET_COLOR} : ${TARGET_PORT}) ==="
docker rm -f ${APP_NAME}-${TARGET_COLOR} 2>/dev/null || true
docker run -d --name ${APP_NAME}-${TARGET_COLOR} --restart always \
  -p 127.0.0.1:${TARGET_PORT}:3000 ${ENV_ARGS} ${APP_NAME}:latest

echo "=== 3. Sağlık kontrolü ==="
HEALTHY=0
for i in $(seq 1 40); do
  CODE=$(curl -s -o /dev/null -w "%{http_code}" http://127.0.0.1:${TARGET_PORT}${HEALTH_PATH} || true)
  if echo "$CODE" | grep -qE "^(200|307|308)$"; then HEALTHY=1; echo "Hazır (HTTP $CODE)"; break; fi
  sleep 1
done

if [ "${HEALTHY}" -ne 1 ]; then
  echo "HATA: Yeni container sağlık kontrolünü geçemedi, eski sürüm yayında kalıyor."
  docker logs ${APP_NAME}-${TARGET_COLOR} --tail 50 || true
  docker rm -f ${APP_NAME}-${TARGET_COLOR} || true
  exit 1
fi

echo "=== 4. Trafik yeni container'a aktarılıyor (kesintisiz) ==="
PREV_UPSTREAM=$(cat "${UPSTREAM_FILE}" 2>/dev/null || true)
echo "server 127.0.0.1:${TARGET_PORT};" > "${UPSTREAM_FILE}"
if ! sudo -n nginx -t >/dev/null 2>&1 || ! sudo -n systemctl reload nginx; then
  echo "HATA: Nginx yeniden yuklenemedi (sifresiz sudo izni yok?). Eski surum yayinda birakiliyor."
  echo "${PREV_UPSTREAM}" > "${UPSTREAM_FILE}"
  docker rm -f ${APP_NAME}-${TARGET_COLOR} 2>/dev/null || true
  exit 1
fi

echo "=== 5. Eski container kapatılıyor ==="
sleep 2
docker rm -f ${APP_NAME}-${ACTIVE_COLOR} 2>/dev/null || true
docker image prune -f >/dev/null 2>&1 || true
rm -rf release

echo "=== Deploy tamamlandı (${APP_NAME} -> ${TARGET_PORT}) ==="
