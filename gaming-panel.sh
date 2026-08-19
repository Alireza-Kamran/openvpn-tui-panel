#!/bin/bash
# Gaming OpenVPN Management Panel

MGR="/usr/local/bin/gaming-vpn.sh"

RED='\033[0;31m'; GRN='\033[0;32m'; YLW='\033[1;33m'
BLU='\033[0;34m'; CYN='\033[0;36m'; BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'

header() {
    clear
    echo -e "${BOLD}${CYN}"
    echo "  ╔════════════════════════════════════════╗"
    echo "  ║          Gaming OpenVPN Panel          ║"
    echo "  ║        relay: vpn.example.com:8585     ║"
    echo "  ╚════════════════════════════════════════╝"
    echo -e "${NC}"
    # service status line
    if systemctl is-active openvpn@gaming &>/dev/null; then
        echo -e "  Service: ${GRN}● running${NC}    Users: $(ls /etc/openvpn/gaming-users/*.conf 2>/dev/null | wc -l) total"
    else
        echo -e "  Service: ${RED}● stopped${NC}"
    fi
    echo ""
}

pause() {
    echo ""
    read -rp "  Press Enter to continue..." _
}

ask() {
    echo -en "${BLU}  $1 ${NC}" >&2
    read -r REPLY
    echo "$REPLY"
}

confirm() {
    echo -en "${YLW}  $1 [y/N]: ${NC}"
    read -r ans
    [[ "$ans" =~ ^[Yy]$ ]]
}

# ── screens ───────────────────────────────────────────────────────────────────

screen_list() {
    header
    $MGR list
    pause
}

screen_status() {
    header
    $MGR status
    pause
}

screen_show() {
    header
    local user
    user=$(ask "Username to inspect:")
    [[ -z "$user" ]] && return
    echo ""
    $MGR show "$user"
    pause
}

screen_add() {
    header
    echo -e "${BOLD}  ── Add User ──${NC}\n"
    local user traffic days
    user=$(ask "Username:")
    [[ -z "$user" ]] && return
    traffic=$(ask "Traffic limit in GB (0 = unlimited):")
    days=$(ask "Day limit (0 = unlimited):")
    echo ""
    $MGR add "$user" "${traffic:-0}" "${days:-0}"
    echo ""
    if [[ -f "/root/vpn-clients/$user.ovpn" ]]; then
        echo -e "${DIM}  Config saved to: /root/vpn-clients/$user.ovpn${NC}"
    fi
    pause
}

screen_del() {
    header
    echo -e "${BOLD}  ── Delete User ──${NC}\n"
    $MGR list
    local user
    user=$(ask "Username to delete:")
    [[ -z "$user" ]] && return
    confirm "Delete $user? This revokes their certificate permanently." || return
    echo ""
    $MGR del "$user"
    pause
}

screen_revoke() {
    header
    echo -e "${BOLD}  ── Disable / Enable User ──${NC}\n"
    $MGR list
    echo ""
    local user action
    user=$(ask "Username:")
    [[ -z "$user" ]] && return
    echo ""
    echo -e "  ${BLU}1)${NC} Disable (revoke access, keep cert)"
    echo -e "  ${BLU}2)${NC} Enable"
    echo ""
    action=$(ask "Choice [1-2]:")
    echo ""
    case "$action" in
        1) $MGR revoke "$user" ;;
        2) $MGR enable "$user" ;;
        *) echo -e "${RED}  Invalid choice${NC}" ;;
    esac
    pause
}

screen_kick() {
    header
    echo -e "${BOLD}  ── Kick User ──${NC}\n"
    $MGR status
    local user
    user=$(ask "Username to disconnect:")
    [[ -z "$user" ]] && return
    echo ""
    $MGR kick "$user"
    pause
}

screen_traffic() {
    header
    echo -e "${BOLD}  ── Traffic Limit ──${NC}\n"
    $MGR list
    echo ""
    local user gb
    user=$(ask "Username:")
    [[ -z "$user" ]] && return
    gb=$(ask "New traffic limit in GB (0 = unlimited):")
    echo ""
    $MGR set-traffic "$user" "${gb:-0}"
    pause
}

screen_days() {
    header
    echo -e "${BOLD}  ── Day Limit / Expiry ──${NC}\n"
    $MGR list
    echo ""
    local user choice days
    user=$(ask "Username:")
    [[ -z "$user" ]] && return
    echo ""
    echo -e "  ${BLU}1)${NC} Set new expiry (N days from today)"
    echo -e "  ${BLU}2)${NC} Renew / extend (+N more days)"
    echo -e "  ${BLU}3)${NC} Remove expiry (unlimited)"
    echo ""
    choice=$(ask "Choice [1-3]:")
    echo ""
    case "$choice" in
        1)
            days=$(ask "Days from today:")
            $MGR set-days "$user" "${days:-0}"
            ;;
        2)
            days=$(ask "Extra days to add (default 30):")
            $MGR renew "$user" "${days:-30}"
            ;;
        3)
            $MGR set-days "$user" 0
            ;;
        *)
            echo -e "${RED}  Invalid choice${NC}"
            ;;
    esac
    pause
}

screen_reset_traffic() {
    header
    echo -e "${BOLD}  ── Reset Traffic Counter ──${NC}\n"
    $MGR list
    echo ""
    local user
    user=$(ask "Username to reset:")
    [[ -z "$user" ]] && return
    confirm "Reset traffic counter for $user to 0?" || return
    echo ""
    $MGR reset-traffic "$user"
    pause
}

screen_config() {
    header
    echo -e "${BOLD}  ── Get .ovpn Config ──${NC}\n"
    $MGR list
    echo ""
    local user
    user=$(ask "Username:")
    [[ -z "$user" ]] && return
    local path="/root/vpn-clients/$user.ovpn"
    if [[ -f "$path" ]]; then
        echo ""
        echo -e "${DIM}  File: $path${NC}"
        echo ""
        echo -e "  ${BLU}1)${NC} Print to screen"
        echo -e "  ${BLU}2)${NC} Show file path only"
        echo ""
        local choice
        choice=$(ask "Choice [1-2]:")
        if [[ "$choice" == "1" ]]; then
            echo ""
            echo -e "${DIM}─────────────────────────────────────────${NC}"
            cat "$path"
            echo -e "${DIM}─────────────────────────────────────────${NC}"
        else
            echo ""
            echo -e "  ${GRN}$path${NC}"
        fi
    else
        echo -e "${RED}  No config found for $user${NC}"
    fi
    pause
}

screen_service() {
    header
    echo -e "${BOLD}  ── Service Control ──${NC}\n"
    echo -e "  ${BLU}1)${NC} Restart service"
    echo -e "  ${BLU}2)${NC} Stop service"
    echo -e "  ${BLU}3)${NC} Start service"
    echo -e "  ${BLU}4)${NC} View live log"
    echo ""
    local choice
    choice=$(ask "Choice [1-4]:")
    echo ""
    case "$choice" in
        1) systemctl restart openvpn@gaming && echo -e "${GRN}  ✓ Restarted${NC}" ;;
        2) confirm "Stop the VPN service?" && systemctl stop openvpn@gaming && echo -e "${YLW}  Stopped${NC}" ;;
        3) systemctl start openvpn@gaming && echo -e "${GRN}  ✓ Started${NC}" ;;
        4) echo -e "${DIM}  Ctrl+C to exit log view${NC}\n"; tail -f /var/log/openvpn-gaming.log ;;
        *) echo -e "${RED}  Invalid choice${NC}" ;;
    esac
    pause
}

# ── main menu ─────────────────────────────────────────────────────────────────

main_menu() {
    while true; do
        header
        echo -e "  ${BOLD}Users${NC}"
        echo -e "  ${BLU} 1)${NC} List all users"
        echo -e "  ${BLU} 2)${NC} Add user"
        echo -e "  ${BLU} 3)${NC} Delete user"
        echo -e "  ${BLU} 4)${NC} Show user details"
        echo -e "  ${BLU} 5)${NC} Disable / Enable user"
        echo -e "  ${BLU} 6)${NC} Kick (disconnect) user"
        echo ""
        echo -e "  ${BOLD}Limits${NC}"
        echo -e "  ${BLU} 7)${NC} Set traffic limit"
        echo -e "  ${BLU} 8)${NC} Set day limit / renew"
        echo -e "  ${BLU} 9)${NC} Reset traffic counter"
        echo ""
        echo -e "  ${BOLD}Server${NC}"
        echo -e "  ${BLU}10)${NC} Live server status"
        echo -e "  ${BLU}11)${NC} Get .ovpn config file"
        echo -e "  ${BLU}12)${NC} Service control / logs"
        echo ""
        echo -e "  ${BLU} 0)${NC} Exit"
        echo ""

        local choice
        choice=$(ask "Select [0-12]:")

        case "$choice" in
            1)  screen_list ;;
            2)  screen_add ;;
            3)  screen_del ;;
            4)  screen_show ;;
            5)  screen_revoke ;;
            6)  screen_kick ;;
            7)  screen_traffic ;;
            8)  screen_days ;;
            9)  screen_reset_traffic ;;
            10) screen_status ;;
            11) screen_config ;;
            12) screen_service ;;
            0)  clear; exit 0 ;;
            *)  echo -e "${RED}  Invalid choice${NC}"; sleep 1 ;;
        esac
    done
}

main_menu
