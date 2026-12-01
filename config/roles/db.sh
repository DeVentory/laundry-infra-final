# PostgreSQL 16 주 · 대기 공통 설정. MODE=primary|standby (deploy.sh가 변수를 앞에 붙여 실행)
PGVER=16
CONF=/etc/postgresql/$PGVER/main
DATA=/var/lib/postgresql/$PGVER/main
psql_su() { sudo -u postgres psql -v ON_ERROR_STOP=1 -qAt "$@"; }

# 1) 설정: 접속 허용, 복제. 두 서버 설정을 같게 둬서 승격 후에도 그대로 쓴다.
cat > $CONF/conf.d/90-laundry.conf <<CONF
listen_addresses = '*'
password_encryption = scram-sha-256
wal_level = replica
max_wal_senders = 10
max_replication_slots = 10
wal_keep_size = '256MB'
max_slot_wal_keep_size = '2GB'   # 대기 서버가 오래 멈춰도 슬롯 때문에 주 서버 디스크가 차지 않게
hot_standby = on
wal_log_hints = on
log_connections = off
CONF

# 2) pg_hba: 관리 구역만 다시 쓴다(web→앱 DB, data·ops→복제·백업, ops→수집). 원격 접속은 모두 hostssl(암호화 연결만 허용, 12/01)
sed -i '/# BEGIN laundry/,/# END laundry/d' $CONF/pg_hba.conf
cat >> $CONF/pg_hba.conf <<HBA
# BEGIN laundry (config/roles/db.sh가 관리)
hostssl    laundry      laundry      192.168.10.0/24   scram-sha-256
hostssl    laundry      laundry      192.168.30.0/24   scram-sha-256
hostssl    replication  replicator   192.168.20.0/24   scram-sha-256
hostssl    replication  replicator   192.168.30.0/24   scram-sha-256
hostssl    postgres     failover     192.168.30.0/24   scram-sha-256
# END laundry
HBA

if [ "$MODE" = primary ]; then
  # 설정만 다시 읽고, 재시작이 필요한 값이 바뀐 경우에만 재시작한다(운영 중인 주 서버를 불필요하게 끊지 않기 위해)
  systemctl reload postgresql@$PGVER-main
  sleep 1
  if [ "$(psql_su -c "SELECT count(*) FROM pg_settings WHERE pending_restart")" != 0 ] || \
     [ "$(psql_su -c 'SHOW listen_addresses')" != '*' ]; then
    systemctl restart postgresql@$PGVER-main
    echo "설정 변경으로 재시작"
  fi
  psql_su <<SQL
DO \$\$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'laundry') THEN CREATE ROLE laundry LOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'replicator') THEN CREATE ROLE replicator LOGIN REPLICATION; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'failover') THEN CREATE ROLE failover LOGIN; END IF;
END \$\$;
ALTER ROLE laundry PASSWORD '$DB_APP_PASSWORD';
ALTER ROLE replicator PASSWORD '$DB_REPL_PASSWORD';
ALTER ROLE failover PASSWORD '$DB_FAILOVER_PASSWORD';
-- 감시 스크립트(ops-1)용 최소 권한: 승격, 이전 주 서버를 읽기 전용으로 막기(펜싱), 설정 다시 읽기. 슈퍼유저 아님.
GRANT EXECUTE ON FUNCTION pg_promote(boolean, integer) TO failover;
GRANT EXECUTE ON FUNCTION pg_reload_conf() TO failover;
GRANT ALTER SYSTEM ON PARAMETER default_transaction_read_only TO failover;
SQL
  if [ "$(psql_su -c "SELECT 1 FROM pg_database WHERE datname='laundry'")" != 1 ]; then
    sudo -u postgres createdb -O laundry laundry
  fi
  echo "$SCHEMA_B64" | base64 -d | PGPASSWORD="$DB_APP_PASSWORD" psql -v ON_ERROR_STOP=1 -q -h 127.0.0.1 -U laundry -d laundry
  if [ "$(psql_su -c "SELECT 1 FROM pg_replication_slots WHERE slot_name='$SLOT'")" != 1 ]; then
    psql_su -c "SELECT pg_create_physical_replication_slot('$SLOT')" >/dev/null
  fi
  echo "주 서버 준비: 역할 · DB · 스키마 · 복제 슬롯($SLOT)"
  psql_su -c "SELECT 'in_recovery=' || pg_is_in_recovery()"
else
  # 대기 서버: 이미 이 주 서버를 따라가는 중이면 건너뛴다
  if [ -f $DATA/standby.signal ] && grep -qF "host=$PRIMARY_HOST " $DATA/postgresql.auto.conf 2>/dev/null \
     && [ "$(psql_su -c 'SELECT pg_is_in_recovery()' 2>/dev/null)" = t ]; then
    systemctl reload postgresql@$PGVER-main  # pg_hba · 설정 변경 반영
    echo "이미 $PRIMARY_HOST의 대기 서버로 동작 중(설정 다시 읽음)"
  else
    # 안전장치: 이 서버가 쓰기 가능한 주 서버(복구 중 아님 · 읽기 전용 아님 · laundry DB 있음)면 지우지 않는다
    role=$(psql_su -c "SELECT CASE WHEN pg_is_in_recovery() THEN 'standby' WHEN current_setting('default_transaction_read_only')='on' THEN 'fenced' WHEN NOT EXISTS (SELECT 1 FROM pg_database WHERE datname='laundry') THEN 'empty' ELSE 'primary' END" 2>/dev/null || true)
    if [ "$role" = primary ] && [ "${FORCE_REBUILD:-no}" != yes ]; then
      echo "중단: $(hostname)은 쓰기 가능한 주 서버라 대기 서버로 다시 만들지 않음(정말이면 FORCE_REBUILD=yes)"; exit 1
    fi
    systemctl stop postgresql@$PGVER-main
    rm -rf $DATA
    # 비밀번호는 표준 입력으로 넘겨 sudo 명령줄 · 로그에 남지 않게 한다
    printf '%s\n' "$DB_REPL_PASSWORD" | sudo -u postgres bash -c 'read -r PGPASSWORD; export PGPASSWORD; exec pg_basebackup -h "$1" -U replicator -D "$2" -X stream -S "$3" -R -c fast' _ "$PRIMARY_HOST" "$DATA" "$SLOT"
    chmod 700 $DATA
    systemctl start postgresql@$PGVER-main
    echo "대기 서버 시작: $PRIMARY_HOST에서 기본 백업 후 스트리밍 복제"
  fi
  sleep 2
  psql_su -c "SELECT 'in_recovery=' || pg_is_in_recovery() || ', status=' || coalesce((SELECT status FROM pg_stat_wal_receiver), 'none')"
fi

# 3) postgres_exporter: 로컬 소켓(peer 인증)으로 접속. 역할은 주 서버에서 만들면 대기 서버로 복제된다.
if [ "$MODE" = primary ]; then
  psql_su <<SQL
DO \$\$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'prometheus') THEN CREATE ROLE prometheus LOGIN; END IF;
END \$\$;
GRANT pg_monitor TO prometheus;
SQL
fi
cat > /etc/default/prometheus-postgres-exporter <<ENVF
DATA_SOURCE_NAME='user=prometheus host=/run/postgresql dbname=postgres sslmode=disable'
ARGS=""
ENVF
systemctl restart prometheus-postgres-exporter
sleep 2
curl -s localhost:9187/metrics | grep -E '^pg_up'
