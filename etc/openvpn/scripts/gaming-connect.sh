#!/bin/bash
# Called by OpenVPN on each client connection. Exit 1 = block.

USERS_DIR="/etc/openvpn/gaming-users"
CONF="$USERS_DIR/$common_name.conf"

# No config file = allow (pre-management users)
[[ -f "$CONF" ]] || { logger -t gaming-vpn "CONNECT $common_name (unmanaged) from $trusted_ip"; exit 0; }

user_get() { grep "^$1=" "$CONF" | cut -d= -f2-; }

STATUS=$(user_get STATUS)
EXPIRE=$(user_get EXPIRE_DATE)
TRAFFIC_LIMIT=$(user_get TRAFFIC_LIMIT)
TRAFFIC_USED=$(user_get TRAFFIC_USED)

case "$STATUS" in
    active) ;;
    *) logger -t gaming-vpn "BLOCKED $common_name: status=$STATUS"; exit 1 ;;
esac

if [[ "$EXPIRE" != "unlimited" ]]; then
    NOW=$(date +%s)
    EXPIRE_EPOCH=$(date -d "$EXPIRE" +%s 2>/dev/null || echo 0)
    if (( EXPIRE_EPOCH < NOW )); then
        sed -i "s/^STATUS=.*/STATUS=expired/" "$CONF"
        logger -t gaming-vpn "BLOCKED $common_name: account expired ($EXPIRE)"
        exit 1
    fi
fi

if (( TRAFFIC_LIMIT > 0 && TRAFFIC_USED >= TRAFFIC_LIMIT )); then
    sed -i "s/^STATUS=.*/STATUS=overlimit/" "$CONF"
    logger -t gaming-vpn "BLOCKED $common_name: traffic limit reached"
    exit 1
fi

logger -t gaming-vpn "CONNECT $common_name from $trusted_ip"
exit 0
