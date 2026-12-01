# ops-1: Prometheus 수집 대상, blackbox 감시, DB 백업(cron). 주소는 deploy.sh가 넘긴다.
# 1) Prometheus
cat > /etc/prometheus/prometheus.yml <<PROM
global:
  scrape_interval: 15s
  evaluation_interval: 15s
# 알림(12/01 추가): 규칙은 laundry-rules.yml, 전달은 같은 VM의 Alertmanager
rule_files:
  - /etc/prometheus/laundry-rules.yml
alerting:
  alertmanagers:
    - static_configs:
        - targets: ['127.0.0.1:9093']
scrape_configs:
  - job_name: node
    static_configs:
      - targets: [$NODE_TARGETS]
  - job_name: postgres
    static_configs:
      - targets: [$PG_TARGETS]
  - job_name: blackbox_lb
    scrape_interval: 5s
    metrics_path: /probe
    params:
      module: [http_2xx]
    static_configs:
      - targets: ['http://$LB_IP/healthz', 'http://$LB_IP/']
    relabel_configs:
      - source_labels: [__address__]
        target_label: __param_target
      - source_labels: [__param_target]
        target_label: instance
      - target_label: __address__
        replacement: 127.0.0.1:9115
  - job_name: blackbox_web
    scrape_interval: 5s
    metrics_path: /probe
    params:
      module: [http_2xx]
    static_configs:
      - targets: [$WEB_HEALTH_TARGETS]
    relabel_configs:
      - source_labels: [__address__]
        target_label: __param_target
      - source_labels: [__param_target]
        target_label: instance
      - target_label: __address__
        replacement: 127.0.0.1:9115
PROM
# 보관 기간: 과제 기간 동안(30일)
grep -q 'retention' /etc/default/prometheus || sed -i 's|^ARGS="|ARGS="--storage.tsdb.retention.time=30d |' /etc/default/prometheus
# 1-1) 알림 규칙: 서비스(LB) · web · DB 주 서버 · 복제 · VM · 디스크. 'for'는 V7 라우터 전환 끊김(최대 약 4초)보다 길게.
cat > /etc/prometheus/laundry-rules.yml <<'RULES'
groups:
  - name: laundry
    interval: 5s
    rules:
      - alert: ServiceDown
        expr: probe_success{job="blackbox_lb", instance=~".*/healthz"} == 0
        for: 15s
        labels: {severity: critical}
        annotations: {summary: "LB 경유 /healthz 실패(사용자에게 서비스 중단)"}
      - alert: WebInstanceDown
        expr: probe_success{job="blackbox_web"} == 0
        for: 15s
        labels: {severity: warning}
        annotations: {summary: "web 한 대의 /healthz 실패(LB가 남은 web으로 처리 중인지 확인)"}
      - alert: DBPrimaryMissing
        expr: count(pg_up == 1 and pg_replication_is_replica == 0) < 1 or absent(pg_replication_is_replica == 0)
        for: 15s
        labels: {severity: critical}
        annotations: {summary: "쓰기 가능한 주 DB가 보이지 않음(감시 스크립트의 승격 여부 확인)"}
      - alert: DBReplicationBroken
        expr: sum(pg_replication_slot_slot_is_active) < 1 or absent(pg_replication_slot_slot_is_active)
        for: 30s
        labels: {severity: critical}
        annotations: {summary: "복제 슬롯이 비활성(대기 서버 없음 → 다음 장애 때 자동 승격 불가)"}
      - alert: DBReplicationLagHigh
        expr: max(pg_replication_slots_pg_wal_lsn_diff) > 512 * 1024 * 1024
        for: 2m
        labels: {severity: warning}
        annotations: {summary: "대기 서버가 512MB 넘게 뒤처짐(슬롯 상한 2GB 전에 확인)"}
      - alert: TargetDown
        expr: up == 0
        for: 30s
        labels: {severity: warning}
        annotations: {summary: "수집 대상 응답 없음(VM 또는 exporter)"}
      - alert: DiskSpaceLow
        expr: node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"} < 0.15
        for: 5m
        labels: {severity: warning}
        annotations: {summary: "루트 디스크 여유 15% 미만"}
RULES
promtool check rules /etc/prometheus/laundry-rules.yml | tail -1
promtool check config /etc/prometheus/prometheus.yml | tail -1
systemctl restart prometheus

# 1-2) Alertmanager: 같은 VM의 webhook 수신기로 전달해 /var/log/laundry-alerts.log에 남긴다.
#      이그레스 거부 정책상 외부 메신저 · 메일로는 보낼 수 없음(보내려면 해당 주소만 이그레스 허용 필요).
dpkg -s prometheus-alertmanager >/dev/null 2>&1 || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq prometheus-alertmanager >/dev/null
cat > /etc/prometheus/alertmanager.yml <<'AM'
route:
  receiver: log
  group_by: [alertname]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 1h
receivers:
  - name: log
    webhook_configs:
      - url: http://127.0.0.1:9095/alert
        send_resolved: true
AM
cat > /usr/local/bin/laundry-alert-log <<'PY'
#!/usr/bin/env python3
# Alertmanager webhook 수신기: 받은 알림을 한 줄씩 기록한다(상태 · 이름 · 심각도 · 시작/해결 시각 · 요약).
import json, datetime
from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get('Content-Length', 0))) or b'{}')
        now = datetime.datetime.now(datetime.timezone.utc).strftime('%F %T')
        with open('/var/log/laundry-alerts.log', 'a') as f:
            for a in body.get('alerts', []):
                f.write(f"{now} {a.get('status')} {a['labels'].get('alertname')} {a['labels'].get('severity','')} "
                        f"start={a.get('startsAt','')[:19]} end={a.get('endsAt','')[:19]} {a['labels'].get('instance','')} "
                        f"{a.get('annotations',{}).get('summary','')}\n")
        self.send_response(200); self.end_headers()
    def log_message(self, *a): pass
HTTPServer(('127.0.0.1', 9095), H).serve_forever()
PY
chmod 755 /usr/local/bin/laundry-alert-log
cat > /etc/systemd/system/laundry-alert-log.service <<'UNIT'
[Unit]
Description=Laundry alert webhook logger
[Service]
ExecStart=/usr/local/bin/laundry-alert-log
Restart=always
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now laundry-alert-log >/dev/null 2>&1; systemctl restart laundry-alert-log
amtool check-config /etc/prometheus/alertmanager.yml 2>&1 | grep -E 'SUCCESS|FAIL' | head -1
systemctl enable prometheus-alertmanager >/dev/null 2>&1; systemctl restart prometheus-alertmanager

# 2) DB 백업: 15분마다 주 서버를 찾아 pg_dump(-Fc), 최근 96개(약 24시간) 보관
install -d -m 700 /var/backups/laundry
umask 077
cat > /root/.pgpass <<PGPASS
*:5432:laundry:laundry:$DB_APP_PASSWORD
PGPASS
umask 022
cat > /usr/local/bin/laundry-backup <<'BK'
#!/bin/bash
# 주 서버(pg_is_in_recovery = false)를 찾아 덤프한다. 결과는 /var/backups/laundry/, 기록은 /var/log/laundry-backup.log
set -uo pipefail
HOSTS="__DB_HOSTS__"
DIR=/var/backups/laundry
export PGCONNECT_TIMEOUT=5   # 단절된 서버에서 TCP 시간 초과(수 분)만큼 기다리지 않게
for h in ${HOSTS//,/ }; do
  # 대기 서버와 읽기 전용으로 막힌(펜싱) 이전 주 서버는 건너뛴다
  if [ "$(psql -h $h -U laundry -d laundry -qAtc "SELECT NOT pg_is_in_recovery() AND current_setting('default_transaction_read_only')='off'" 2>/dev/null)" = t ]; then
    f=$DIR/laundry-$(date +%Y%m%dT%H%M%S).dump
    start=$(date +%s.%N)
    if pg_dump -h $h -U laundry -d laundry -Fc -f $f.part && mv $f.part $f; then
      echo "$(date '+%F %T') ok host=$h file=$(basename $f) bytes=$(stat -c %s $f) sec=$(echo "$(date +%s.%N) - $start" | bc)" >> /var/log/laundry-backup.log
    else
      rm -f $f.part; echo "$(date '+%F %T') FAIL dump host=$h" >> /var/log/laundry-backup.log; exit 1
    fi
    ls -1t $DIR/*.dump | tail -n +97 | xargs -r rm -f
    exit 0
  fi
done
echo "$(date '+%F %T') FAIL no-primary" >> /var/log/laundry-backup.log; exit 1
BK
sed -i "s|__DB_HOSTS__|$DB_HOSTS|" /usr/local/bin/laundry-backup
chmod 750 /usr/local/bin/laundry-backup
echo "*/15 * * * * root /usr/local/bin/laundry-backup" > /etc/cron.d/laundry-backup
command -v bc >/dev/null || apt-get install -y -qq bc >/dev/null
/usr/local/bin/laundry-backup && tail -1 /var/log/laundry-backup.log

# 3) DB 페일오버 감시(laundry-failover): 주 서버가 연속 THRESHOLD번 응답하지 않고 대기 서버는 정상일 때만 승격한다.
#    둘 다 응답하지 않으면 네트워크(가상 라우터) 문제로 보고 승격하지 않는다(V7: 라우터 전환 때 최대 약 4초 끊김).
#    승격 뒤 이전 주 서버가 다시 살아나면 읽기 전용으로 막아(펜싱) 주 서버 2개(split-brain)를 막는다.
install -d -m 700 /var/lib/laundry-failover
umask 077
printf "PGPASSWORD=%s\nINTERVAL=%s\nTHRESHOLD=%s\nCHECK_TIMEOUT=%s\n" "$DB_FAILOVER_PASSWORD" "${FO_INTERVAL:-0.5}" "${FO_THRESHOLD:-3}" "${FO_CHECK_TIMEOUT:-1}" > /etc/laundry-failover.env
umask 022
# 상태 파일: 없거나 yes면 새로 쓰고, auto(기본)면 deploy가 판정한 주 · 대기와 다를 때 다시 쓴다
# (페일오버 뒤 대기를 다시 만들고 나서 STANDBY가 빈 채로 남아 자동 승격이 꺼지는 것을 막음)
want=$(printf 'PRIMARY=%s\nSTANDBY=%s\n' "$DB_PRIMARY" "$DB_STANDBY")
have=$(grep -E '^(PRIMARY|STANDBY)=' /var/lib/laundry-failover/state 2>/dev/null || true)
if [ ! -f /var/lib/laundry-failover/state ] || [ "${RESET_FAILOVER_STATE:-auto}" = yes ] || \
   { [ "${RESET_FAILOVER_STATE:-auto}" = auto ] && [ "$want" != "$have" ]; }; then
  printf 'PRIMARY=%s\nSTANDBY=%s\nFENCE=\n' "$DB_PRIMARY" "$DB_STANDBY" > /var/lib/laundry-failover/state
  echo "감시 상태 갱신: PRIMARY=$DB_PRIMARY STANDBY=$DB_STANDBY"
fi
cat > /usr/local/bin/laundry-failover <<'FO'
#!/bin/bash
set -u
STATE=/var/lib/laundry-failover/state
LOG=/var/log/laundry-failover.log
INTERVAL=${INTERVAL:-0.5}
THRESHOLD=${THRESHOLD:-3}
CHECK_TIMEOUT=${CHECK_TIMEOUT:-1}
# libpq connect_timeout은 2초 미만을 2초로 올리므로, 짧은 판정은 timeout 명령으로 자른다
q() { timeout "$CHECK_TIMEOUT" env PGCONNECT_TIMEOUT=2 psql -h "$1" -U failover -d postgres -qAtX -c "$2" 2>/dev/null; }
# 승격은 판정용 짧은 제한(CHECK_TIMEOUT)을 쓰지 않는다: 중간에 끊으면 서버에서는 승격이 진행되는데 상태 저장 · 펜싱이 빠진다
qlong() { timeout 35 env PGCONNECT_TIMEOUT=5 psql -h "$1" -U failover -d postgres -qAtX -c "$2" 2>/dev/null; }
log() { echo "$(date '+%F %T.%3N') $*" >> $LOG; }
save() { printf 'PRIMARY=%s\nSTANDBY=%s\nFENCE=%s\n' "$PRIMARY" "$STANDBY" "$FENCE" > $STATE.tmp && mv $STATE.tmp $STATE; }
fails=0
log "start threshold=${THRESHOLD} interval=${INTERVAL}s check_timeout=${CHECK_TIMEOUT}s"
while true; do
  source $STATE
  r=$(q "$PRIMARY" 'SELECT pg_is_in_recovery()')
  if [ "$r" = f ]; then
    [ $fails -gt 0 ] && log "primary $PRIMARY ok again after $fails failure(s)"
    fails=0
  else
    fails=$((fails + 1))
    log "primary $PRIMARY check failed ($fails/$THRESHOLD) result='${r}'"
    if [ $fails -ge $THRESHOLD ] && [ -n "$STANDBY" ]; then
      s=$(q "$STANDBY" 'SELECT pg_is_in_recovery()')
      if [ "$s" = t ]; then
        log "PROMOTE start standby=$STANDBY"
        p=$(qlong "$STANDBY" 'SELECT pg_promote(true, 30)')
        # 응답을 못 받았어도 실제로 승격됐으면 성공으로 처리
        [ "$p" = t ] || [ "$(qlong "$STANDBY" 'SELECT pg_is_in_recovery()')" = f ] && p=t
        if [ "$p" = t ]; then
          log "PROMOTE done new_primary=$STANDBY old_primary=$PRIMARY"
          FENCE=$PRIMARY; PRIMARY=$STANDBY; STANDBY=; save; fails=0
        else
          log "PROMOTE failed result='${p}'"
        fi
      else
        if [ "$s" = f ]; then
          # 대기 서버가 이미 쓰기 가능 = 앞선 승격이 늦게 끝난 경우. 상태를 넘기고 이전 주 서버를 펜싱 대상으로
          log "standby $STANDBY already promoted -> take over state"
          FENCE=$PRIMARY; PRIMARY=$STANDBY; STANDBY=; save; fails=0
        else
          log "standby $STANDBY not usable (result='${s}') -> no promotion (network problem suspected)"
        fi
      fi
    fi
  fi
  # 펜싱: 이전 주 서버가 쓰기 가능 상태로 돌아오면 읽기 전용으로 바꾼다
  if [ -n "$FENCE" ] && [ "$(q "$FENCE" 'SELECT pg_is_in_recovery()')" = f ]; then
    if [ "$(q "$FENCE" "SELECT current_setting('default_transaction_read_only')")" = off ]; then
      q "$FENCE" 'ALTER SYSTEM SET default_transaction_read_only = on' >/dev/null && q "$FENCE" 'SELECT pg_reload_conf()' >/dev/null \
        && log "FENCED old_primary=$FENCE (default_transaction_read_only=on)"
    fi
  fi
  sleep $INTERVAL
done
FO
chmod 750 /usr/local/bin/laundry-failover
cat > /etc/systemd/system/laundry-failover.service <<UNIT
[Unit]
Description=Laundry DB failover watchdog
After=network-online.target

[Service]
EnvironmentFile=/etc/laundry-failover.env
ExecStart=/usr/local/bin/laundry-failover
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable laundry-failover >/dev/null 2>&1
systemctl restart laundry-failover
sleep 3
tail -2 /var/log/laundry-failover.log
cat /var/lib/laundry-failover/state
