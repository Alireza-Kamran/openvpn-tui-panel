#!/bin/bash
# Gaming OpenVPN Management
# Usage: gaming-vpn <command> [args]

OPENVPN_DIR="/etc/openvpn"
EASYRSA_DIR="$OPENVPN_DIR/easy-rsa"
USERS_DIR="$OPENVPN_DIR/gaming-users"
CONFIGS_DIR="/root/vpn-clients"
SERVER_NAME="gaming"
RELAY_HOST="vpn.example.com"
RELAY_PORT="8585"
MGMT_PORT="7505"
STATUS_FILE="/var/log/openvpn-gaming-status.log"

RED='\033[0;31m'; GRN='\033[0;32m'; YLW='\033[1;33m'
BLU='\033[0;34m'; CYN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

die()  { echo -e "${RED}Error: $*${NC}" >&2; exit 1; }
info() { echo -e "${GRN}✓ $*${NC}"; }
warn() { echo -e "${YLW}! $*${NC}"; }

# ── user data helpers ──────────────────────────────────────────────────────────

user_exists() { [[ -f "$USERS_DIR/$1.conf" ]]; }

user_get() { grep "^$2=" "$USERS_DIR/$1.conf" 2>/dev/null | cut -d= -f2-; }

user_set() {
    local f="$USERS_DIR/$1.conf"
    if grep -q "^$2=" "$f" 2>/dev/null; then
        sed -i "s|^$2=.*|$2=$3|" "$f"
    else
        echo "$2=$3" >> "$f"
    fi
}

gb_to_bytes() { echo $(( $1 * 1024 * 1024 * 1024 )); }

format_bytes() {
    awk -v b="$1" 'BEGIN {
        if (b == 0) { print "0 B"; exit }
        if (b >= 1073741824) printf "%.2f GB\n", b/1073741824
        else if (b >= 1048576) printf "%.1f MB\n", b/1048576
        else printf "%.0f KB\n", b/1024
    }'
}

# ── management interface ───────────────────────────────────────────────────────

mgmt_cmd() {
    { echo "$1"; sleep 0.3; echo "quit"; } | nc -w 2 127.0.0.1 "$MGMT_PORT" 2>/dev/null
}

kill_client() {
    mgmt_cmd "kill $1" | grep -q "SUCCESS"
}

is_connected() {
    awk -F',' -v cn="$1" '$1==cn{found=1} END{exit !found}' "$STATUS_FILE" 2>/dev/null
}

# bytes currently in-flight for an active session (rx + tx from status file)
get_live_bytes() {
    awk -F',' -v cn="$1" '$1==cn{print $3+$4; found=1} END{if(!found) print 0}' "$STATUS_FILE" 2>/dev/null
}

# stored + live session bytes combined
get_total_traffic() {
    local stored live
    stored=$(user_get "$1" TRAFFIC_USED); stored=${stored:-0}
    live=$(get_live_bytes "$1")
    echo $(( stored + live ))
}

# ── .ovpn generator ────────────────────────────────────────────────────────────

gen_ovpn() {
    local username=$1
    local ca cert key ta
    ca=$(cat "$OPENVPN_DIR/ca.crt")
    cert=$(openssl x509 -in "$EASYRSA_DIR/pki/issued/$username.crt")
    key=$(cat "$EASYRSA_DIR/pki/private/$username.key")
    ta=$(cat "$OPENVPN_DIR/ta.key")

    mkdir -p "$CONFIGS_DIR"
    cat > "$CONFIGS_DIR/$username.ovpn" <<OVPN
client
dev tun
proto udp
remote $RELAY_HOST $RELAY_PORT
resolv-retry infinite
nobind
persist-key
persist-tun
float
remote-cert-tls server

cipher AES-256-GCM
auth SHA256
tls-version-min 1.2
tls-cipher TLS-ECDHE-ECDSA-WITH-AES-256-GCM-SHA384
hand-window 30

compress lz4-v2

# Gaming optimizations
mssfix 1400
reneg-sec 0
explicit-exit-notify 1
connect-retry 2 5

sndbuf 0
rcvbuf 0
verb 3
key-direction 1

<ca>
$ca
</ca>
<cert>
$cert
</cert>
<key>
$key
</key>
<tls-auth>
$ta
</tls-auth>
OVPN
    chmod 600 "$CONFIGS_DIR/$username.ovpn"
}

# ── commands ───────────────────────────────────────────────────────────────────

cmd_add() {
    local username=${1:-}
    local traffic_gb=${2:-0}
    local days=${3:-0}

    [[ -z "$username" ]] && die "Usage: gaming-vpn add <username> [traffic_gb] [days]"
    [[ "$username" =~ ^[a-zA-Z0-9_-]+$ ]] || die "Invalid username — use letters, numbers, dash, underscore"
    user_exists "$username" && die "User $username already exists"

    info "Generating certificate for $username..."
    cd "$EASYRSA_DIR"
    EASYRSA_BATCH=1 EASYRSA_ALGO=ec EASYRSA_CURVE=prime256v1 EASYRSA_CERT_EXPIRE=3650 \
        ./easyrsa build-client-full "$username" nopass 2>&1 | grep -E "^(Write|Data Base|Error)" || true

    local created expire_date traffic_bytes
    created=$(date +%Y-%m-%d)

    if (( days > 0 )); then
        expire_date=$(date -d "+${days} days" +%Y-%m-%d)
    else
        expire_date="unlimited"
    fi
    traffic_bytes=$(( traffic_gb > 0 ? $(gb_to_bytes "$traffic_gb") : 0 ))

    cat > "$USERS_DIR/$username.conf" <<EOF
CREATED=$created
EXPIRE_DATE=$expire_date
TRAFFIC_LIMIT=$traffic_bytes
TRAFFIC_USED=0
STATUS=active
DAY_LIMIT=$days
EOF

    gen_ovpn "$username"

    echo ""
    echo -e "${BOLD}  User:${NC}           $username"
    echo -e "${BOLD}  Config:${NC}         $CONFIGS_DIR/$username.ovpn"
    echo -e "${BOLD}  Traffic limit:${NC}  $([ "$traffic_gb" -eq 0 ] && echo "unlimited" || echo "${traffic_gb} GB")"
    echo -e "${BOLD}  Expires:${NC}        $([ "$days" -eq 0 ] && echo "unlimited" || echo "$expire_date ($days days)")"
    echo ""
}

cmd_del() {
    local username=${1:-}
    [[ -z "$username" ]] && die "Usage: gaming-vpn del <username>"
    user_exists "$username" || die "User $username not found"

    if is_connected "$username"; then
        kill_client "$username" && warn "Disconnected active session of $username"
    fi

    cd "$EASYRSA_DIR"
    EASYRSA_BATCH=1 ./easyrsa revoke "$username" 2>&1 | tail -1
    EASYRSA_BATCH=1 ./easyrsa gen-crl 2>&1 | tail -1
    cp "$EASYRSA_DIR/pki/crl.pem" "$OPENVPN_DIR/crl.pem"

    rm -f "$USERS_DIR/$username.conf" "$USERS_DIR/$username.conf.lock"
    rm -f "$CONFIGS_DIR/$username.ovpn"
    info "User $username deleted"
}

cmd_revoke() {
    local username=${1:-}
    [[ -z "$username" ]] && die "Usage: gaming-vpn revoke <username>"
    user_exists "$username" || die "User $username not found"
    user_set "$username" STATUS disabled
    is_connected "$username" && kill_client "$username" && warn "Disconnected active session"
    info "User $username disabled"
}

cmd_enable() {
    local username=${1:-}
    [[ -z "$username" ]] && die "Usage: gaming-vpn enable <username>"
    user_exists "$username" || die "User $username not found"
    local status
    status=$(user_get "$username" STATUS)
    [[ "$status" == "expired" ]] && die "User is expired — use 'renew' first"
    user_set "$username" STATUS active
    info "User $username enabled"
}

cmd_kick() {
    local username=${1:-}
    [[ -z "$username" ]] && die "Usage: gaming-vpn kick <username>"
    if is_connected "$username"; then
        kill_client "$username" && info "Kicked $username" || die "Failed to kick $username (management interface error)"
    else
        warn "$username is not currently connected"
    fi
}

cmd_list() {
    local any=0
    echo ""
    printf "${BOLD}%-16s %-11s %-25s %-14s %-10s${NC}\n" "USER" "STATUS" "TRAFFIC  USED / LIMIT" "EXPIRES" "ONLINE"
    printf '%s\n' "────────────────────────────────────────────────────────────────────────────────"

    for conf in "$USERS_DIR"/*.conf; do
        [[ -f "$conf" ]] || continue
        any=1
        local username
        username=$(basename "$conf" .conf)

        local status expire tl tu
        status=$(user_get "$username" STATUS)
        expire=$(user_get "$username" EXPIRE_DATE)
        tl=$(user_get "$username" TRAFFIC_LIMIT)
        tu=$(get_total_traffic "$username")

        # auto-update expired status
        if [[ "$status" == "active" && "$expire" != "unlimited" ]]; then
            local now ep
            now=$(date +%s); ep=$(date -d "$expire" +%s 2>/dev/null || echo 0)
            (( ep < now )) && { status="expired"; user_set "$username" STATUS expired; }
        fi

        local tstr
        if (( tl == 0 )); then
            tstr="$(format_bytes "$tu") / ∞"
        else
            tstr="$(format_bytes "$tu") / $(format_bytes "$tl")"
        fi

        local online color
        online=$(is_connected "$username" && echo "● YES" || echo "  no")
        case "$status" in
            active)    color=$GRN ;;
            disabled)  color=$YLW ;;
            expired|overlimit) color=$RED ;;
            *)         color=$NC ;;
        esac

        printf "${color}%-16s %-11s %-25s %-14s %-10s${NC}\n" \
            "$username" "$status" "$tstr" "$expire" "$online"
    done

    (( any )) || echo "  (no users)"
    echo ""
}

cmd_show() {
    local username=${1:-}
    [[ -z "$username" ]] && die "Usage: gaming-vpn show <username>"
    user_exists "$username" || die "User $username not found"

    local status expire tl stored created days
    status=$(user_get "$username" STATUS)
    expire=$(user_get "$username" EXPIRE_DATE)
    tl=$(user_get "$username" TRAFFIC_LIMIT)
    stored=$(user_get "$username" TRAFFIC_USED); stored=${stored:-0}
    created=$(user_get "$username" CREATED)
    days=$(user_get "$username" DAY_LIMIT)

    local live tu
    live=$(get_live_bytes "$username")
    tu=$(( stored + live ))

    echo ""
    echo -e "${BOLD}══ $username ══${NC}"
    echo -e "  ${BLU}Created:${NC}  $created"
    echo -e "  ${BLU}Status:${NC}   $status"
    echo -e "  ${BLU}Expires:${NC}  $expire"

    if (( tl == 0 )); then
        echo -e "  ${BLU}Traffic:${NC}  $(format_bytes "$tu") used / unlimited"
    else
        local pct
        pct=$(awk -v u="$tu" -v l="$tl" 'BEGIN{printf "%.1f", u*100/l}')
        echo -e "  ${BLU}Traffic:${NC}  $(format_bytes "$tu") / $(format_bytes "$tl") (${pct}%)"
    fi
    (( live > 0 )) && echo -e "  ${BLU}Stored:${NC}   $(format_bytes "$stored")  +  ${GRN}live session: $(format_bytes "$live")${NC}"

    if is_connected "$username"; then
        local line rx tx since
        line=$(awk -F',' -v cn="$username" '$1==cn{print}' "$STATUS_FILE" 2>/dev/null)
        rx=$(echo "$line" | cut -d, -f3)
        tx=$(echo "$line" | cut -d, -f4)
        since=$(echo "$line" | cut -d, -f5)
        echo -e "  ${GRN}Online since:${NC}  $since"
        echo -e "  ${GRN}Session DL/UL:${NC} $(format_bytes "${tx:-0}") ↓  $(format_bytes "${rx:-0}") ↑"
    else
        echo -e "  ${YLW}Not connected${NC}"
    fi

    [[ -f "$CONFIGS_DIR/$username.ovpn" ]] && echo -e "  ${BLU}Config:${NC}   $CONFIGS_DIR/$username.ovpn"
    echo ""
}

cmd_set_traffic() {
    local username=${1:-} gb=${2:-}
    [[ -z "$username" || -z "$gb" ]] && die "Usage: gaming-vpn set-traffic <username> <gb>"
    user_exists "$username" || die "User $username not found"
    [[ "$gb" =~ ^[0-9]+$ ]] || die "GB must be a number (0 = unlimited)"

    local bytes
    bytes=$(( gb > 0 ? $(gb_to_bytes "$gb") : 0 ))
    user_set "$username" TRAFFIC_LIMIT "$bytes"
    local status; status=$(user_get "$username" STATUS)
    [[ "$status" == "overlimit" ]] && user_set "$username" STATUS active
    info "Traffic limit for $username → $([ "$gb" -eq 0 ] && echo "unlimited" || echo "${gb}GB")"
}

cmd_set_days() {
    local username=${1:-} days=${2:-}
    [[ -z "$username" || -z "$days" ]] && die "Usage: gaming-vpn set-days <username> <days>"
    user_exists "$username" || die "User $username not found"
    [[ "$days" =~ ^[0-9]+$ ]] || die "Days must be a number (0 = unlimited)"

    local expire
    if (( days == 0 )); then
        expire="unlimited"
    else
        expire=$(date -d "+${days} days" +%Y-%m-%d)
    fi
    user_set "$username" EXPIRE_DATE "$expire"
    user_set "$username" DAY_LIMIT "$days"
    local status; status=$(user_get "$username" STATUS)
    [[ "$status" == "expired" ]] && user_set "$username" STATUS active
    info "Expiry for $username → $expire"
}

cmd_renew() {
    local username=${1:-} extra=${2:-30}
    [[ -z "$username" ]] && die "Usage: gaming-vpn renew <username> [days=30]"
    user_exists "$username" || die "User $username not found"

    local current_expire
    current_expire=$(user_get "$username" EXPIRE_DATE)
    [[ "$current_expire" == "unlimited" ]] && { info "$username already has unlimited access"; return; }

    local base now ep new_expire
    now=$(date +%s)
    ep=$(date -d "$current_expire" +%s 2>/dev/null || echo 0)
    # extend from today if already expired, otherwise extend from expiry date
    if (( ep < now )); then
        new_expire=$(date -d "+${extra} days" +%Y-%m-%d)
    else
        new_expire=$(date -d "$current_expire +${extra} days" +%Y-%m-%d)
    fi
    user_set "$username" EXPIRE_DATE "$new_expire"
    user_set "$username" STATUS active
    info "Renewed $username → expires $new_expire (+${extra} days)"
}

cmd_reset_traffic() {
    local username=${1:-}
    [[ -z "$username" ]] && die "Usage: gaming-vpn reset-traffic <username>"
    user_exists "$username" || die "User $username not found"
    user_set "$username" TRAFFIC_USED 0
    local status; status=$(user_get "$username" STATUS)
    [[ "$status" == "overlimit" ]] && user_set "$username" STATUS active
    info "Traffic counter reset for $username"
}

cmd_config() {
    local username=${1:-}
    [[ -z "$username" ]] && die "Usage: gaming-vpn config <username>"
    [[ -f "$CONFIGS_DIR/$username.ovpn" ]] || die "No config found for $username — try 'add' first"
    cat "$CONFIGS_DIR/$username.ovpn"
}

cmd_regen_config() {
    local username=${1:-}
    [[ -z "$username" ]] && die "Usage: gaming-vpn regen-config <username>"
    user_exists "$username" || die "User $username not found"
    gen_ovpn "$username"
    info "Config regenerated: $CONFIGS_DIR/$username.ovpn"
}

cmd_status() {
    echo ""
    echo -e "${BOLD}══ Gaming VPN Server ══${NC}"
    if systemctl is-active openvpn@gaming &>/dev/null; then
        echo -e "  Service:   ${GRN}running${NC}"
    else
        echo -e "  Service:   ${RED}stopped${NC}"
    fi
    echo -e "  Relay:     ${BLU}$RELAY_HOST:$RELAY_PORT/UDP${NC}"

    local total active
    total=$(ls "$USERS_DIR"/*.conf 2>/dev/null | wc -l)
    active=$(grep -l "^STATUS=active" "$USERS_DIR"/*.conf 2>/dev/null | wc -l)
    echo -e "  Users:     $total total, $active active"
    echo ""

    echo -e "${BOLD}Connected clients:${NC}"
    local found=0
    while IFS=',' read -r cn addr rx tx since rest; do
        [[ "$cn" =~ ^[a-zA-Z0-9_-] ]] || continue
        echo -e "  ${GRN}●${NC} $cn  from $addr  rx:$(format_bytes "${rx:-0}") tx:$(format_bytes "${tx:-0}")  since $since"
        (( found++ ))
    done < <(sed -n '/^Common Name/,/^ROUTING TABLE/p' "$STATUS_FILE" 2>/dev/null \
             | grep -v "^Common\|^ROUTING\|^$")
    (( found )) || echo "  (nobody connected)"
    echo ""
}

cmd_check_limits() {
    # designed to be called by cron
    local now
    now=$(date +%s)
    for conf in "$USERS_DIR"/*.conf; do
        [[ -f "$conf" ]] || continue
        local u; u=$(basename "$conf" .conf)
        local status expire tl tu
        status=$(user_get "$u" STATUS); [[ "$status" == "active" ]] || continue
        expire=$(user_get "$u" EXPIRE_DATE)
        tl=$(user_get "$u" TRAFFIC_LIMIT)
        tu=$(get_total_traffic "$u")   # stored + any live session bytes

        if [[ "$expire" != "unlimited" ]]; then
            local ep; ep=$(date -d "$expire" +%s 2>/dev/null || echo 0)
            if (( ep < now )); then
                user_set "$u" STATUS expired
                is_connected "$u" && kill_client "$u"
                logger -t gaming-vpn "check-limits: expired $u"
                continue
            fi
        fi

        if (( tl > 0 && tu >= tl )); then
            user_set "$u" STATUS overlimit
            is_connected "$u" && kill_client "$u"
            logger -t gaming-vpn "check-limits: overlimit $u (${tu}/${tl} bytes)"
        fi
    done
}

# ── help ───────────────────────────────────────────────────────────────────────

usage() {
    cat <<EOF

${BOLD}Gaming OpenVPN Manager${NC}  (relay: $RELAY_HOST:$RELAY_PORT)

${BOLD}Usage:${NC} gaming-vpn <command> [args]

${BOLD}User management:${NC}
  add <user> [traffic_gb] [days]    Create user  (0 or omit = unlimited)
  del <user>                         Delete user and revoke certificate
  revoke <user>                      Disable user without deleting
  enable <user>                      Re-enable a disabled user
  kick <user>                        Force-disconnect active session

${BOLD}Limits:${NC}
  set-traffic <user> <gb>            Change traffic limit (0 = unlimited)
  set-days    <user> <days>          Set new expiry from today (0 = unlimited)
  renew       <user> [days=30]       Extend expiry (+N days from now/current expire)
  reset-traffic <user>               Zero out traffic counter

${BOLD}Info:${NC}
  list                               Table of all users + live status
  show    <user>                     Detailed info for one user
  status                             Server status + connected clients
  config  <user>                     Print .ovpn to stdout
  regen-config <user>                Rebuild .ovpn file (relay host update etc)

${BOLD}Examples:${NC}
  gaming-vpn add alice 50 30         50 GB, 30 days
  gaming-vpn add guest               unlimited
  gaming-vpn renew alice 30          +30 days
  gaming-vpn set-traffic alice 100   bump limit to 100 GB
  gaming-vpn reset-traffic alice     reset counter (monthly reset)
  gaming-vpn list

EOF
}

# ── main ───────────────────────────────────────────────────────────────────────

mkdir -p "$USERS_DIR" "$CONFIGS_DIR"

cmd=${1:-help}; shift || true
case "$cmd" in
    add)                      cmd_add "$@" ;;
    del|delete|rm|remove)     cmd_del "$@" ;;
    revoke|disable)           cmd_revoke "$@" ;;
    enable)                   cmd_enable "$@" ;;
    kick)                     cmd_kick "$@" ;;
    list|ls)                  cmd_list ;;
    show|info)                cmd_show "$@" ;;
    status)                   cmd_status ;;
    set-traffic|traffic)      cmd_set_traffic "$@" ;;
    set-days|days)            cmd_set_days "$@" ;;
    renew)                    cmd_renew "$@" ;;
    reset-traffic|reset)      cmd_reset_traffic "$@" ;;
    config|get-config|ovpn)   cmd_config "$@" ;;
    regen-config|regen)       cmd_regen_config "$@" ;;
    check-limits)             cmd_check_limits ;;
    help|--help|-h)           usage ;;
    *)                        die "Unknown command: $cmd — run 'gaming-vpn help'" ;;
esac
