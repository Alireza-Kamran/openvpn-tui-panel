#!/bin/bash
# Called by OpenVPN on client disconnect. Accumulates traffic usage.

USERS_DIR="/etc/openvpn/gaming-users"
CONF="$USERS_DIR/$common_name.conf"

[[ -f "$CONF" ]] || exit 0

SESSION_BYTES=$(( ${bytes_sent:-0} + ${bytes_received:-0} ))

(
    flock 200
    CURRENT=$(grep "^TRAFFIC_USED=" "$CONF" | cut -d= -f2-)
    NEW=$(( ${CURRENT:-0} + SESSION_BYTES ))
    sed -i "s/^TRAFFIC_USED=.*/TRAFFIC_USED=$NEW/" "$CONF"
    TRAFFIC_LIMIT=$(grep "^TRAFFIC_LIMIT=" "$CONF" | cut -d= -f2-)
    if (( TRAFFIC_LIMIT > 0 && NEW >= TRAFFIC_LIMIT )); then
        sed -i "s/^STATUS=active/STATUS=overlimit/" "$CONF"
        logger -t gaming-vpn "OVERLIMIT $common_name: ${NEW}/${TRAFFIC_LIMIT} bytes"
    fi
) 200>"$CONF.lock"

rm -f "$CONF.lock"
logger -t gaming-vpn "DISCONNECT $common_name: session=${SESSION_BYTES}B duration=${time_duration}s"
exit 0
