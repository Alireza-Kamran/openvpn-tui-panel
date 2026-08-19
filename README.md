<div align="center">

# 🎮 openvpn-tui-panel

**A per-user OpenVPN manager with traffic quotas, expiry, and QoS — terminal UI plus a scriptable CLI.**

![License](https://img.shields.io/badge/License-MIT-2ea44f?style=flat-square)
![Shell](https://img.shields.io/badge/Bash-4%2B-2ea44f?style=flat-square&logo=gnu-bash&logoColor=white)
![OpenVPN](https://img.shields.io/badge/OpenVPN-2.5%2B-2ea44f?style=flat-square&logo=openvpn&logoColor=white)
![Storage](https://img.shields.io/badge/state-flat%20files-2ea44f?style=flat-square)

[![English](https://img.shields.io/badge/lang-English-2ea44f?style=for-the-badge)](#english)
[![فارسی](https://img.shields.io/badge/زبان-فارسی-2ea44f?style=for-the-badge)](#فارسی)

</div>

---

<a name="english"></a>

Create accounts with a **traffic quota** and an **expiry date**, hand out ready-made
`.ovpn` files, watch live connections, and enforce limits automatically at connect
time. No database, no web stack — just Bash, OpenVPN, and easy-rsa. State lives in one
plain-text file per user.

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

---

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

---

## Requirements

- Linux with **OpenVPN 2.5+** (DCO supported) and **easy-rsa 3**
- `root` privileges
- `bash` 4+, plus `nc` (OpenBSD netcat) for the management-interface queries
- An existing easy-rsa PKI (CA, server cert/key, `ta.key`) — **not shipped**, see below

---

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

---

## Usage

Run the TUI:

```bash
gaming-panel
```

Or drive it directly:

| Command | Action |
|---|---|
| `gaming-vpn add alice 50 30` | Create user — 50 GB, 30 days (`0`/omit = unlimited) |
| `gaming-vpn config alice > alice.ovpn` | Export the user's `.ovpn` |
| `gaming-vpn renew alice 30` | Extend expiry by 30 days |
| `gaming-vpn set-traffic alice 100` | Raise the traffic cap to 100 GB |
| `gaming-vpn reset-traffic alice` | Zero the usage counter (e.g. monthly) |
| `gaming-vpn revoke alice` | Disable without deleting |
| `gaming-vpn kick alice` | Force-disconnect a live session |
| `gaming-vpn list` | Table of all users + live status |

Full command list: run `gaming-vpn` with no arguments.

---

## Notes

- **Traffic accounting is per-session**, written on disconnect. A user well over quota
  mid-session is stopped at the *next* connect, not torn down instantly.
- **Server config template** uses sensible gaming defaults (AES-256-GCM, `tun-mtu 1300`,
  `mssfix 1260`, `keepalive 3 15`, DSCP EF via the QoS hook). Tune to your link.
- Rules and state are plain files under `/etc/openvpn/` — back them up, but keep keys and
  the `gaming-users/` directory out of any public repository.

---

## License

MIT — see [LICENSE](LICENSE).

---

<div dir="rtl">
<a name="فارسی"></a>

## فارسی

**مدیریت کاربرمحور OpenVPN با سهمیه ترافیک، تاریخ انقضا و QoS — همراه با رابط متنی و خط فرمان.**

حساب‌ها را با **سهمیه ترافیک** و **تاریخ انقضا** بسازید، فایل آماده `.ovpn` تحویل بدهید،
اتصال‌های زنده را ببینید و محدودیت‌ها را به‌صورت خودکار هنگام اتصال اعمال کنید. بدون
پایگاه‌داده و بدون وب — فقط Bash و OpenVPN و easy-rsa. وضعیت هر کاربر در یک فایل متنی
ساده نگهداری می‌شود.

### این ابزار چه کاری می‌کند

- **حساب کاربری** با سقف ترافیک (گیگابایت) و انقضا (روز) اختیاری. مقدار `0` یعنی نامحدود.
- **اعمال خودکار محدودیت** — اسکریپت `client-connect` کاربر منقضی‌شده یا از سقف‌گذشته را رد
  می‌کند (`AUTH_FAILED`)؛ اسکریپت `client-disconnect` مصرف همان نشست را به مجموع کاربر اضافه می‌کند.
- **نمای زنده** — جدول همه کاربران با وضعیت متصل/بیکار و میزان مصرف، به‌همراه صفحه وضعیت
  سرور از طریق رابط مدیریتی OpenVPN.
- **تحویل کانفیگ** — ساخت و چاپ فایل `.ovpn` هر کاربر (با گواهی‌ها به‌صورت inline) و ساخت
  دوباره گروهی هنگام تغییر آدرس رله.
- **QoS** — اسکریپت `up` بسته‌های UDP خودِ تونل را کم‌تأخیر (DSCP EF) علامت می‌زند و ظرفیت
  conntrack را بالا می‌برد تا ترافیک بازی زیر بار روان بماند.
- **دو رابط** — یک منوی متنی (`gaming-panel.sh`) روی همان خط فرمانی (`gaming-vpn`) که از
  اسکریپت یا cron هم قابل صدا زدن است.

### پیش‌نیازها

لینوکس با **OpenVPN 2.5 به بالا** و **easy-rsa 3**، دسترسی root، bash نسخه ۴ به بالا و
`nc` (نت‌کت). همچنین یک PKI آماده از easy-rsa (گواهی CA، گواهی و کلید سرور و `ta.key`) که
**همراه مخزن نیست** — خودتان بسازید.

### نصب

```bash
install -m 755 bin/gaming-vpn.sh /usr/local/bin/gaming-vpn.sh
ln -sf /usr/local/bin/gaming-vpn.sh /usr/local/bin/gaming-vpn
install -m 755 gaming-panel.sh /usr/local/bin/gaming-panel
install -m 644 etc/openvpn/gaming.conf /etc/openvpn/gaming.conf
install -d /etc/openvpn/scripts
install -m 755 etc/openvpn/scripts/*.sh /etc/openvpn/scripts/
systemctl enable --now openvpn@gaming
```

**آدرس رله را تنظیم کنید:** مقدار `RELAY_HOST` (و `RELAY_PORT`) را در ابتدای
`bin/gaming-vpn.sh` روی هاست عمومی خودتان بگذارید — مقدار پیش‌فرض `vpn.example.com:8585`
فقط یک نمونه است. این مقدار داخل هر فایل `.ovpn` نوشته می‌شود؛ بعد از تغییر آن،
`gaming-vpn regen-config <user>` را اجرا کنید.

### استفاده

منوی متنی: `gaming-panel` — یا مستقیم از خط فرمان:

| دستور | کار |
|---|---|
| `gaming-vpn add alice 50 30` | ساخت کاربر — ۵۰ گیگابایت، ۳۰ روز (`0` = نامحدود) |
| `gaming-vpn config alice` | چاپ فایل `.ovpn` کاربر |
| `gaming-vpn renew alice 30` | تمدید ۳۰ روزه |
| `gaming-vpn set-traffic alice 100` | افزایش سقف به ۱۰۰ گیگابایت |
| `gaming-vpn revoke alice` | غیرفعال‌سازی بدون حذف |
| `gaming-vpn list` | جدول کاربران و وضعیت زنده |

فهرست کامل دستورها: `gaming-vpn` را بدون آرگومان اجرا کنید.

### نکته‌ها

- **حساب ترافیک بر پایه هر نشست** است و هنگام قطع نوشته می‌شود؛ کاربری که وسط نشست از سقف
  می‌گذرد در اتصال بعدی متوقف می‌شود، نه بلافاصله.
- کانفیگ سرور با تنظیمات مناسب بازی آماده شده (AES-256-GCM، `tun-mtu 1300`، `mssfix 1260`،
  `keepalive 3 15`، و DSCP EF از طریق اسکریپت QoS).
- کلیدها و پوشه `gaming-users/` را هرگز در مخزن عمومی قرار ندهید.

</div>

---

<div align="center"><sub>

**More by me** · [lbmgr](https://github.com/Alireza-Kamran/lbmgr) · [getsignalz](https://github.com/Alireza-Kamran/getsignalz) · [openvpn-tui-panel](https://github.com/Alireza-Kamran/openvpn-tui-panel)

Built by [Alireza-Kamran](https://github.com/Alireza-Kamran) · 📍 Iran

</sub></div>
