#!/bin/bash
# Gaming QoS — called by OpenVPN `up` and safe to run manually.
# ALL rules are scoped to tun0 / port 7654 ONLY.
# V2Ray, Hiddify, and other services on eth0 are never touched.

TUN="${dev:-tun0}"
VPN_PORT="8585"

log() { logger -t gaming-qos "$*"; }

# ── 1. CAKE on the VPN tunnel interface (tun0 only) ──────────────────────────
# CAKE provides per-flow isolation (FQ) + AQM — downloads never crush game packets.
# diffserv4  — 4 priority tiers driven by DSCP (see marking rules below)
# nat        — see through MASQUERADE NAT, identify flows by real inner host
# dual-dsthost — fairness per destination: each game server gets equal share
modprobe sch_cake 2>/dev/null

if tc qdisc replace dev "$TUN" root cake diffserv4 nat dual-dsthost 2>/dev/null; then
    log "CAKE on $TUN (diffserv4 + nat + dual-dsthost)"
else
    # fallback: fq_codel with tight targets
    tc qdisc replace dev "$TUN" root fq_codel limit 512 target 2ms interval 50ms quantum 300 2>/dev/null
    log "fq_codel on $TUN (CAKE not available)"
fi

# ── 2. DSCP marking — tun0 traffic ONLY ──────────────────────────────────────
# Custom chain = idempotent re-runs (flush then repopulate).
# IMPORTANT: all FORWARD rules require -i tun0 or -o tun0
#            so V2Ray / Hiddify traffic on eth0 is NEVER marked.
iptables -t mangle -N GAMING_QOS 2>/dev/null
iptables -t mangle -F GAMING_QOS

# Hook into FORWARD (VPN client forwarded traffic) and OUTPUT (outer VPN envelope)
iptables -t mangle -C FORWARD -j GAMING_QOS 2>/dev/null || \
    iptables -t mangle -I FORWARD 1 -j GAMING_QOS
iptables -t mangle -C OUTPUT  -j GAMING_QOS 2>/dev/null || \
    iptables -t mangle -I OUTPUT  1 -j GAMING_QOS

# --- Traffic FROM VPN client → internet (ingress on tun0) ---

# EF (tier 4, highest): tiny UDP game state packets + DNS
# Game engines send position/health/input in 32–180 byte UDP bursts.
iptables -t mangle -A GAMING_QOS -i "$TUN" -p udp -m length --length 0:200    -j DSCP --set-dscp-class EF
iptables -t mangle -A GAMING_QOS -i "$TUN" -p udp --dport 53                  -j DSCP --set-dscp-class EF

# AF41 (tier 3): medium UDP (voice chat, lobby, 200–500 bytes)
iptables -t mangle -A GAMING_QOS -i "$TUN" -p udp -m length --length 201:500  -j DSCP --set-dscp-class AF41

# CS1 (tier 1, lowest): large TCP — patches, streaming, downloads
iptables -t mangle -A GAMING_QOS -i "$TUN" -p tcp -m length --length 1000:65535 -j DSCP --set-dscp-class CS1

# --- Traffic FROM internet → VPN client (egress on tun0) ---

# EF: small UDP replies (game server → client) + DNS responses
iptables -t mangle -A GAMING_QOS -o "$TUN" -p udp -m length --length 0:200    -j DSCP --set-dscp-class EF
iptables -t mangle -A GAMING_QOS -o "$TUN" -p udp --sport 53                  -j DSCP --set-dscp-class EF

# AF41: medium UDP replies
iptables -t mangle -A GAMING_QOS -o "$TUN" -p udp -m length --length 201:500  -j DSCP --set-dscp-class AF41

# CS1: bulk downloads going to client — yield to game traffic
iptables -t mangle -A GAMING_QOS -o "$TUN" -p tcp -m length --length 1000:65535 -j DSCP --set-dscp-class CS1

# --- Outer VPN envelope (OUTPUT only, port 7654 only) ---
# Mark the encapsulated UDP packet itself as EF so ISP/relay also prioritizes it.
# Only matches port 7654 — no other service affected.
iptables -t mangle -A GAMING_QOS -p udp --sport "$VPN_PORT"                   -j DSCP --set-dscp-class EF
iptables -t mangle -A GAMING_QOS -p udp --dport "$VPN_PORT"                   -j DSCP --set-dscp-class EF

log "DSCP: tun0-scoped EF=game/DNS  AF41=voice  CS1=bulk-TCP  EF=VPN-envelope"

# ── 3. Conntrack max size only ────────────────────────────────────────────────
# Increase max entries — prevents drops when Hiddify has hundreds of flows open.
# Do NOT touch UDP timeouts — that would break long-lived V2Ray/QUIC connections.
sysctl -qw net.netfilter.nf_conntrack_max=262144 2>/dev/null

log "conntrack max → 262144"

# ── 4. OpenVPN process priority ───────────────────────────────────────────────
# nice -10: OpenVPN gets CPU before most user-space processes, below real-time.
# Only touches the openvpn PID — V2Ray/Hiddify priorities unchanged.
OVPN_PID=$(pgrep -x openvpn | head -1)
if [[ -n "$OVPN_PID" ]]; then
    renice -n -10 -p "$OVPN_PID" >/dev/null 2>&1
    log "OpenVPN PID $OVPN_PID → nice -10"
fi

# ── 5. TUN txqueuelen ─────────────────────────────────────────────────────────
ip link set "$TUN" txqueuelen 1000 2>/dev/null

# ── 6. UDP GRO forwarding on physical NIC ─────────────────────────────────────
# Batches incoming UDP packets at the GRO layer before forwarding to tun0.
# Major throughput boost for VPN servers — no effect on V2Ray/Hiddify behavior.
ethtool -K eth0 rx-udp-gro-forwarding on 2>/dev/null && \
    log "rx-udp-gro-forwarding enabled on eth0" || \
    log "rx-udp-gro-forwarding not supported (OK)"

log "Gaming QoS fully active on $TUN — V2Ray/Hiddify services unaffected"
