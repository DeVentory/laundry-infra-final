# Valkey: 내부 주소에서만 받고 비밀번호를 건다. 캐시 전용이라 디스크 저장은 끈다.
CONF=/etc/valkey/valkey.conf
sed -i '/# BEGIN laundry/,/# END laundry/d' $CONF
cat >> $CONF <<VCONF
# BEGIN laundry (config/roles/cache.sh가 관리, 뒤에 쓴 값이 앞의 값을 덮는다)
bind 127.0.0.1 $LISTEN_IP
protected-mode yes
requirepass $CACHE_PASSWORD
maxmemory 256mb
maxmemory-policy allkeys-lru
save ""
appendonly no
# END laundry
VCONF
chmod 640 $CONF
systemctl restart valkey-server
sleep 1
REDISCLI_AUTH="$CACHE_PASSWORD" valkey-cli -h $LISTEN_IP ping
