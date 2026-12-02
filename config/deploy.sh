#!/bin/zsh
# VM 안 설정을 코드로 적용한다(재현 가능하게). Mac에서 실행하고, ops-1을 배스천으로 거쳐 각 VM에 SSH 한다.
# 사용법: config/deploy.sh <단계>   단계: init | db | cache | web | ops | all
# 비밀번호는 config/.generated/secrets.env(600, 저장소 제외)에 처음 한 번 만들고 화면에 출력하지 않는다.
set -euo pipefail
ROOT=${0:A:h:h}
GEN=$ROOT/config/.generated
TF=(${TF_BIN:-$(command -v terraform || echo ~/.local/bin/terraform)} -chdir=$ROOT/terraform)   # TF_BIN으로 바꿀 수 있음
mkdir -p $GEN && chmod 700 $GEN

init() {
  # 1) 접속 설정: Terraform output에서 주소를 읽는다
  local ips; ips=$($TF output -json private_ips)
  local bastion; bastion=$($TF output -raw ssh_command | grep -oE '[0-9.]+$')
  local port; port=$($TF output -raw ssh_command | grep -oE '\-p [0-9]+' | cut -d' ' -f2)
  {
    echo "Host ops-1-bastion"
    echo "  HostName $bastion"
    echo "  Port $port"
    echo "  User ubuntu"
    echo "  UserKnownHostsFile $GEN/known_hosts"
    echo "  StrictHostKeyChecking accept-new"
    echo "  BatchMode yes"
    echo "  ConnectTimeout 10"
    echo "$ips" | python3 -c 'import json,sys
for n,ip in json.load(sys.stdin).items():
    print(f"Host {n}\n  HostName {ip}\n  User ubuntu\n  ProxyJump ops-1-bastion")'
    echo "Host *"
    echo "  UserKnownHostsFile $GEN/known_hosts"
    echo "  StrictHostKeyChecking accept-new"
    echo "  BatchMode yes"
    echo "  ConnectTimeout 10"
  } > $GEN/ssh_config
  echo "$ips" > $GEN/private_ips.json
  # 2) 비밀번호: 없는 항목만 만든다(이미 있는 값은 그대로 둔다). 화면에 출력하지 않는다.
  umask 077; touch $GEN/secrets.env
  for k in DB_APP_PASSWORD DB_REPL_PASSWORD DB_FAILOVER_PASSWORD CACHE_PASSWORD ADMIN_PASSWORD; do
    if ! grep -q "^$k=" $GEN/secrets.env; then
      echo "$k=$(openssl rand -base64 33 | tr -d '/+=' | cut -c1-32)" >> $GEN/secrets.env
      echo "비밀번호 생성: $k (값은 $GEN/secrets.env, 출력하지 않음)"
    fi
  done
  umask 022
  echo "접속 설정: $GEN/ssh_config"
}

# 모든 VM의 cloud-init 완료를 기다린다(apply 직후 바로 설정하면 패키지가 없거나 DB 판별이 틀어질 수 있음)
wait_vms() {
  local n; for n in $(python3 -c "import json;print(' '.join(json.load(open('$GEN/private_ips.json'))))"); do
    rssh $n 'cloud-init status --wait >/dev/null; s=$(cloud-init status | head -1); echo "$(hostname) $s"; [ "$s" = "status: done" ]' || { echo "$n cloud-init 미완료 · 오류 또는 접속 실패"; return 1; }
  done
}

ip_of() { python3 -c "import json;print(json.load(open('$GEN/private_ips.json'))['$1'])"; }
rssh() { ssh -F $GEN/ssh_config "$@"; }

# 원격 스크립트 실행: 변수(비밀번호 포함)는 표준 입력으로 넘겨 명령줄·로그에 남지 않게 한다
run_role() {
  local host=$1 role=$2; shift 2
  {
    echo 'set -euo pipefail'
    sed 's/^\([A-Z_]*\)=\(.*\)$/export \1='"'"'\2'"'"'/' $GEN/secrets.env
    for kv in "$@"; do echo "export ${kv%%=*}='${kv#*=}'"; done
    cat $ROOT/config/roles/$role.sh
  } | rssh $host 'sudo bash -s'
}

# DB 상태: primary(쓰기 가능) / standby(복구 중) / fenced(읽기 전용으로 막힌 이전 주 서버) / empty(설정 전) / ''(응답 없음)
db_role() {
  rssh $1 "sudo -u postgres psql -qAtc \"SELECT CASE WHEN pg_is_in_recovery() THEN 'standby' WHEN current_setting('default_transaction_read_only')='on' THEN 'fenced' WHEN NOT EXISTS (SELECT 1 FROM pg_database WHERE datname='laundry') THEN 'empty' ELSE 'primary' END\"" 2>/dev/null || true
}
# 주 서버 이름을 출력한다. 정확히 하나가 primary일 때, 또는 처음 구축(둘 다 empty)일 때만 정하고 나머지는 실패.
detect_primary() {
  local r1 r2; r1=$(db_role db-1); r2=$(db_role db-2)
  if [[ $r1 == primary && $r2 != primary && -n $r2 ]]; then echo db-1
  elif [[ $r2 == primary && $r1 != primary && -n $r1 ]]; then echo db-2
  elif [[ $r1 == empty && $r2 == empty ]]; then echo db-1      # 새로 만든 VM 두 대
  else echo "주 서버를 판단할 수 없음(db-1=${r1:-응답 없음}, db-2=${r2:-응답 없음}) → 상태 확인 후 DB_PRIMARY_NAME 지정" >&2; return 1; fi
}

db() {
  # 주 서버를 지정하지 않으면 실제 상태를 물어 정한다(페일오버 뒤 기본값으로 실행해 주 서버를 지우는 사고 방지).
  # 대기 서버를 다시 만드는 단계(db.sh standby)는 대상이 쓰기 가능한 주 서버이면 FORCE_REBUILD=yes 없이는 멈춘다.
  local pn=${DB_PRIMARY_NAME:-} sn sql p rp rs
  [[ -n $pn ]] || pn=$(detect_primary) || return 1
  if [[ -n ${DB_PRIMARY_NAME:-} && ${FORCE_REBUILD:-no} != yes ]]; then
    # 직접 지정했을 때: 빈 서버를 주 서버로 삼고 데이터가 있는 상대를 대기로 다시 만드는 실수를 막는다
    [[ $pn == db-1 ]] && rs=$(db_role db-2) || rs=$(db_role db-1); rp=$(db_role $pn)
    if [[ $rp == empty && ( $rs == standby || $rs == fenced || $rs == primary ) ]]; then
      echo "중단: 지정한 주 서버($pn)는 비어 있고 상대는 데이터가 있음($rs) → 확인 후 FORCE_REBUILD=yes"; return 1
    fi
  fi
  [[ $pn == db-1 ]] && sn=db-2 || sn=db-1
  p=$(ip_of $pn)
  sql=$(base64 < $ROOT/app/schema.sql | tr -d '\n')
  echo "== $pn (주 서버)"
  run_role $pn db MODE=primary PRIMARY_HOST=$p SLOT=${sn//-/} SCHEMA_B64=$sql
  echo "== $sn (대기 서버)"
  run_role $sn db MODE=standby PRIMARY_HOST=$p SLOT=${sn//-/} SCHEMA_B64=$sql FORCE_REBUILD=${FORCE_REBUILD:-no}
}

cache() {
  echo "== cache-1"
  run_role cache-1 cache LISTEN_IP=$(ip_of cache-1)
}

web() {
  local tarball=$GEN/app.tgz
  [[ -d $ROOT/app/node_modules ]] || { echo "app/node_modules 없음 → 먼저 (cd app && npm ci)"; return 1; }
  # node_modules까지 Mac에서 묶는다(VM은 외부 npm 레지스트리로 나갈 수 없음). 의존성은 순수 JS라 OS와 무관.
  tar -czf $tarball -C $ROOT/app --exclude .gitkeep .
  for n in web-1 web-2; do
    echo "== $n"
    rssh $n 'sudo mkdir -p /opt/laundry-release && sudo rm -rf /opt/laundry-release/* && sudo tar -xzf - -C /opt/laundry-release' < $tarball
    run_role $n web DB_HOSTS="$(ip_of db-1),$(ip_of db-2)" CACHE_HOST=$(ip_of cache-1) \
      DB_POOL_MAX=${DB_POOL_MAX:-10} DB_IDLE_TIMEOUT_MS=${DB_IDLE_TIMEOUT_MS:-10000} APP_STATS=${APP_STATS:-0} CACHE_DISABLED=${CACHE_DISABLED:-0}
  done
}

ops() {
  local nodes pgs webs pn sn rs
  pn=${DB_PRIMARY_NAME:-}; [[ -n $pn ]] || pn=$(detect_primary) || return 1
  [[ $pn == db-1 ]] && sn=db-2 || sn=db-1
  # 12/02 2차 검토 반영: 페일오버 직후(이전 주 서버가 펜싱된 채)에 이 단계만 먼저 돌리면 펜싱 서버가 대기로 기록되고
  # FENCE가 지워져, 다음 장애 때 감시가 읽기 전용 서버를 주 서버로 넘겨받는다(두 DB 모두 쓰기 불가). 실제 대기일 때만 진행한다.
  rs=$(db_role $sn)
  if [[ $rs != standby && -z ${DB_STANDBY:-} && ${RESET_FAILOVER_STATE:-auto} != no ]]; then
    echo "중단: 대기로 지정할 $sn 이 대기 서버가 아님(${rs:-응답 없음}) → 페일오버 뒤라면 config/deploy.sh db 를 먼저 실행." \
         "감시 상태를 그대로 두고 설정만 다시 적용하려면 RESET_FAILOVER_STATE=no" >&2
    return 1
  fi
  nodes=$(python3 -c "import json;print(', '.join(f\"'{ip}:9100'\" for ip in json.load(open('$GEN/private_ips.json')).values()))")
  pgs="'$(ip_of db-1):9187', '$(ip_of db-2):9187'"
  webs="'http://$(ip_of web-1)/healthz', 'http://$(ip_of web-2)/healthz'"
  echo "== ops-1"
  run_role ops-1 ops NODE_TARGETS="$nodes" PG_TARGETS="$pgs" WEB_HEALTH_TARGETS="$webs" \
    LB_IP=$($TF output -raw service_url | grep -oE '[0-9.]+') DB_HOSTS="$(ip_of db-1),$(ip_of db-2)" \
    DB_PRIMARY=${DB_PRIMARY:-$(ip_of $pn)} DB_STANDBY=${DB_STANDBY:-$(ip_of $sn)} RESET_FAILOVER_STATE=${RESET_FAILOVER_STATE:-auto} \
    FO_INTERVAL=${FO_INTERVAL:-0.5} FO_THRESHOLD=${FO_THRESHOLD:-3} FO_CHECK_TIMEOUT=${FO_CHECK_TIMEOUT:-1}
}

loadgen() {
  # k6: VM은 외부로 나갈 수 없어 Mac에서 공식 릴리스를 받아 SHA-256 확인 후 복사한다(캐시: config/.generated/k6).
  local v=${K6_VERSION:-v2.4.0} c=$GEN/k6-cache; mkdir -p $c
  if [[ ! -x $c/k6-$v ]]; then
    local t=k6-$v-linux-amd64.tar.gz base=https://github.com/grafana/k6/releases/download/$v
    curl -sSL -o $c/$t $base/$t && curl -sSL -o $c/checksums.txt $base/k6-$v-checksums.txt
    (cd $c && grep " $t\$" checksums.txt | shasum -a 256 -c -) || { echo "k6 체크섬 불일치"; return 1; }
    tar -xzf $c/$t -C $c && mv $c/k6-$v-linux-amd64/k6 $c/k6-$v && rm -rf $c/k6-$v-linux-amd64 $c/$t
  fi
  echo "== loadgen-1"
  rssh loadgen-1 'sudo install -m 755 /dev/stdin /usr/local/bin/k6 && k6 version' < $c/k6-$v
  rssh loadgen-1 'mkdir -p ~/load && cat > ~/load/ramp.js' < $ROOT/tests/load/ramp.js
  rssh loadgen-1 'cat > ~/load/run-stages.sh && chmod +x ~/load/run-stages.sh' < $ROOT/tests/load/run-stages.sh
}

case ${1:-} in
  init) init ;;
  db) db ;;
  cache) cache ;;
  web) web ;;
  ops) ops ;;
  loadgen) loadgen ;;
  wait) wait_vms ;;
  all) init; wait_vms; db; cache; web; ops; loadgen ;;
  *) echo "사용법: $0 init|wait|db|cache|web|ops|loadgen|all"; exit 1 ;;
esac
