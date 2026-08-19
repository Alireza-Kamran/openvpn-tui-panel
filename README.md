# openvpn-tui-panel

**A small, dependency-light manager for a per-user OpenVPN service — terminal UI plus a scriptable CLI.**

Create accounts with a **traffic quota** and an **expiry date**, hand out ready-made
`.ovpn` files, watch live connections, and enforce limits automatically at connect
time. No database, no web stack — just Bash, OpenVPN, and easy-rsa. State lives in one
plain-text file per user.

---

## What it does

- **User accounts** with an optional **traffic cap** (GB) and **expiry** (days). `0` = unlimited.
- **Automatic enforcement** — a `client-connect` hook refuses expired or over-quota users
  (`AUTH_FAILED`); a `client-disconnect` hook books the session's bytes back into the
  user's running total.
- **Live view** — table of all users with connected/idle status and usage, plus a server
  status screen driven by the OpenVPN management interface.
- **Config delivery** — generate/print a per-user `.ovpn` (inline CA/cert/key/ta) and
  regenerate it in bulk when the relay host changes.
- **QoS** — an `up` hook marks the tunnel's own UDP as low-latency (DSCP EF) and raises
  conntrack limits, so gameplay traffic stays responsive under load.
- **Two front ends** — a menu-driven TUI (`gaming-panel.sh`) over the same CLI
  (`gaming-vpn`) you can call from scripts or cron.

## Repository layout

```
gaming-panel.sh              # interactive TUI front-end
bin/gaming-vpn.sh            # the manager (CLI backend)  → /usr/local/bin/gaming-vpn.sh
etc/openvpn/gaming.conf      # OpenVPN server config template
etc/openvpn/scripts/
  gaming-connect.sh          # client-connect  hook: quota / expiry gate
  gaming-disconnect.sh       # client-disconnect hook: usage accounting
  gaming-qos.sh              # up hook: DSCP marking + conntrack tuning
```

## Requirements

- Linux with **OpenVPN 2.5+** (DCO supported) and **easy-rsa 3**
- `root` privileges
- `bash` 4+, plus `nc` (OpenBSD netcat) for the management-interface queries
- An existing easy-rsa PKI (CA, server cert/key, `ta.key`) — **not shipped**, see below

## Install

```bash
# 1. the manager
install -m 755 bin/gaming-vpn.sh /usr/local/bin/gaming-vpn.sh
ln -sf /usr/local/bin/gaming-vpn.sh /usr/local/bin/gaming-vpn

# 2. the TUI (optional)
install -m 755 gaming-panel.sh /usr/local/bin/gaming-panel

# 3. server config + hooks
install -m 644 etc/openvpn/gaming.conf /etc/openvpn/gaming.conf
install -d /etc/openvpn/scripts
install -m 755 etc/openvpn/scripts/*.sh /etc/openvpn/scripts/
```

Then start the instance (config name `gaming.conf` → systemd instance `openvpn@gaming`):

```bash
systemctl enable --now openvpn@gaming
```

### PKI (generate your own — never commit it)

`gaming.conf` expects these files, produced by easy-rsa:

```
/etc/openvpn/ca.crt
/etc/openvpn/gaming-server.crt
/etc/openvpn/gaming-server.key
/etc/openvpn/ta.key
/etc/openvpn/crl.pem
```

The manager signs and revokes per-user client certs against that CA. Keys and client
`.ovpn` files are intentionally excluded from this repo (see `.gitignore`).

### Configure your relay

Set `RELAY_HOST` (and `RELAY_PORT`) near the top of `bin/gaming-vpn.sh` to the public
host clients should dial — the default is a placeholder, `vpn.example.com:8585`. This
value is baked into every generated `.ovpn`; after changing it, run
`gaming-vpn regen-config <user>` to refresh existing files.

## Usage

Run the TUI:

```bash
gaming-panel
```

Or drive it directly:

```bash
gaming-vpn add alice 50 30          # 50 GB, 30 days
gaming-vpn add guest                # unlimited
gaming-vpn config alice > alice.ovpn
gaming-vpn renew alice 30           # +30 days
gaming-vpn set-traffic alice 100    # raise cap to 100 GB
gaming-vpn reset-traffic alice      # zero the counter (e.g. monthly)
gaming-vpn revoke alice             # disable without deleting
gaming-vpn kick alice               # force-disconnect a live session
gaming-vpn list                     # all users + live status
```

Full command list: `gaming-vpn` with no arguments.

## Notes

- **Traffic accounting is per-session**, written on disconnect. A user well over quota
  mid-session is stopped at the *next* connect, not torn down instantly.
- **Server config template** uses sensible gaming defaults (AES-256-GCM, `tun-mtu 1300`,
  `mssfix 1260`, `keepalive 3 15`, DSCP EF via the QoS hook). Tune to your link.
- Rules and state are plain files under `/etc/openvpn/` — back them up, but keep keys and
  the `gaming-users/` directory out of any public repository.

## License

MIT — see [LICENSE](LICENSE).
