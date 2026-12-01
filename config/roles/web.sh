# web: Node 앱(systemd) + nginx(리버스 프록시). 앱 파일은 deploy.sh가 /opt/laundry-release에 미리 올린다.
id laundry >/dev/null 2>&1 || useradd --system --home /opt/laundry --shell /usr/sbin/nologin laundry
rm -rf /opt/laundry && cp -a /opt/laundry-release /opt/laundry && chown -R root:root /opt/laundry

install -d -m 750 -o root -g laundry /etc/laundry
umask 027
cat > /etc/laundry/app.env <<ENV
NODE_ENV=production
PORT=3000
LISTEN_HOST=127.0.0.1
DB_HOSTS=$DB_HOSTS
DB_NAME=laundry
DB_USER=laundry
DB_PASSWORD=$DB_APP_PASSWORD
DB_SSL=1
DB_POOL_MAX=${DB_POOL_MAX:-10}
DB_IDLE_TIMEOUT_MS=${DB_IDLE_TIMEOUT_MS:-10000}
APP_STATS=${APP_STATS:-0}
CACHE_URL=$( [ "${CACHE_DISABLED:-0}" = 1 ] || echo "redis://:$CACHE_PASSWORD@$CACHE_HOST:6379" )
CACHE_TTL_SECONDS=30
ADMIN_PASSWORD=$ADMIN_PASSWORD
ENV
chgrp laundry /etc/laundry/app.env && chmod 640 /etc/laundry/app.env
umask 022

cat > /etc/systemd/system/laundry.service <<UNIT
[Unit]
Description=Laundry reservation app
After=network-online.target
Wants=network-online.target

[Service]
User=laundry
Group=laundry
WorkingDirectory=/opt/laundry
EnvironmentFile=/etc/laundry/app.env
ExecStart=/usr/bin/node /opt/laundry/server.js
Restart=always
RestartSec=2
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
UNIT

# nginx: 연결 한도를 명시한다(사전 검증에서 기본 512 때문에 요청 거부가 났음)
sed -i 's/^\s*worker_connections .*/\tworker_connections 4096;/' /etc/nginx/nginx.conf
grep -q 'server_tokens off' /etc/nginx/nginx.conf || sed -i 's/^http {/http {\n\tserver_tokens off;/' /etc/nginx/nginx.conf
# 파일 디스크립터 한도: 기본 1024라 worker_connections 4096을 다 못 쓰고 'Too many open files'가 났다(11/30 부하 시험 3200/s)
grep -q '^worker_rlimit_nofile' /etc/nginx/nginx.conf || sed -i 's/^worker_processes .*/&\nworker_rlimit_nofile 16384;/' /etc/nginx/nginx.conf
# 요청 처리 시간 기록: 서버 안 지연(request_time)과 앱 지연(upstream_response_time)을 분리해 병목 위치를 본다
cat > /etc/nginx/conf.d/timing-log.conf <<'LOGF'
log_format timing '$time_iso8601 $status $request_time $upstream_response_time "$request"';
LOGF
cat > /etc/nginx/sites-available/laundry <<NGINX
upstream laundry_app {
    server 127.0.0.1:3000;
    keepalive 32;
}
server {
    listen 80 default_server;
    server_name _;
    access_log /var/log/nginx/timing.log timing;
    location / {
        proxy_pass http://laundry_app;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_connect_timeout 2s;
        proxy_read_timeout 10s;
        add_header X-Served-By \$hostname always;
    }
}
NGINX
ln -sf /etc/nginx/sites-available/laundry /etc/nginx/sites-enabled/laundry
rm -f /etc/nginx/sites-enabled/default
nginx -t 2>&1 | tail -1

systemctl daemon-reload
systemctl enable --now laundry >/dev/null 2>&1
systemctl restart laundry
systemctl reload nginx
ok=0; for i in $(seq 1 20); do curl -fs -m 2 http://127.0.0.1/healthz && { ok=1; break; }; sleep 1; done; echo
[ $ok = 1 ] || { echo "healthz 실패: $(hostname)"; journalctl -u laundry -n 20 --no-pager; exit 1; }
