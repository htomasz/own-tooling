#!/bin/bash
# =============================================================================
#  lte-phone.sh — zapasowy WAN LTE z telefonu (USB tethering) dla OPNsense
#                 działającego jako VM na Proxmox VE
#
#  Telefon zostaje na hoście (Linux: rndis_host / cdc_ncm / cdc_ether),
#  jego interfejs trafia do dedykowanego bridge'a, a OPNsense dostaje na
#  tym bridge'u stałą kartę virtio (vtnetX), na której robi DHCP.
#
#  Użycie:
#    lte-phone.sh            # tryb planu (dry-run) – nic nie zmienia
#    lte-phone.sh --apply    # wykonanie
#    lte-phone.sh --status   # stan bridge'a i karty w VM
#    lte-phone.sh --help
#
#  Skrypt jest idempotentny – można go uruchamiać wielokrotnie.
# =============================================================================
set -u

# --------------------------- KONFIGURACJA ------------------------------------
# Kolejność (ostatnie wygrywa): wartości poniżej -> plik CONF_FILE -> zmienne
# środowiskowe, np.:  VMID=105 BR=vmbr8 lte-phone.sh --apply
CONF_FILE="${CONF_FILE:-/etc/lte-phone.conf}"

_ENV_VMID="${VMID:-}"; _ENV_VM_NAME_REGEX="${VM_NAME_REGEX:-}"; _ENV_BR="${BR:-}"
_ENV_NIC_MODEL="${NIC_MODEL:-}"; _ENV_WAIT_SECS="${WAIT_SECS:-}"
_ENV_MANAGE_IFACES="${MANAGE_IFACES:-}"

VMID=""                       # ID VM z OPNsense; puste = autodetekcja po nazwie
VM_NAME_REGEX="opnsense|pfsense"  # regex (bez wielkości liter) do autodetekcji VM
BR="vmbr9"                    # bridge dla LTE (tworzony, jeśli nie istnieje)
NIC_MODEL="virtio"            # model karty dodawanej do VM
WAIT_SECS=20                  # ile sekund czekać na interfejs telefonu
MANAGE_IFACES=1               # 1 = dopisz bridge do /etc/network/interfaces

# shellcheck source=/dev/null
[[ -f "$CONF_FILE" ]] && . "$CONF_FILE"

[[ -n "$_ENV_VMID" ]] && VMID="$_ENV_VMID"
[[ -n "$_ENV_VM_NAME_REGEX" ]] && VM_NAME_REGEX="$_ENV_VM_NAME_REGEX"
[[ -n "$_ENV_BR" ]] && BR="$_ENV_BR"
[[ -n "$_ENV_NIC_MODEL" ]] && NIC_MODEL="$_ENV_NIC_MODEL"
[[ -n "$_ENV_WAIT_SECS" ]] && WAIT_SECS="$_ENV_WAIT_SECS"
[[ -n "$_ENV_MANAGE_IFACES" ]] && MANAGE_IFACES="$_ENV_MANAGE_IFACES"

# Sterowniki Linuksa dla tetheringu USB
PHONE_DRIVERS='^(rndis_host|cdc_ncm|cdc_ether)$'
# Klasy interfejsów USB: e0/01 = RNDIS, 02/06 = CDC ECM, 02/0d = CDC NCM
PHONE_USB_CLASSES='^(e0/01|02/06|02/0d)$'
# -----------------------------------------------------------------------------

MODE="plan"
case "${1:-}" in
  --apply)  MODE="apply" ;;
  --status) MODE="status" ;;
  "")       ;;
  -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "Nieznana opcja: $1 (użyj --help)"; exit 2 ;;
esac

c_ok=$'\e[32m'; c_warn=$'\e[33m'; c_err=$'\e[31m'; c_dim=$'\e[2m'; c_off=$'\e[0m'
[[ -t 1 ]] || { c_ok=""; c_warn=""; c_err=""; c_dim=""; c_off=""; }
info() { echo "$*"; }
ok()   { echo "${c_ok}✔${c_off} $*"; }
warn() { echo "${c_warn}!${c_off} $*"; }
die()  { echo "${c_err}✘ $*${c_off}" >&2; exit 1; }

# Wykonuje komendę tylko w trybie --apply; w planie tylko ją wypisuje
run() {
  echo "${c_dim}+ $*${c_off}"
  [[ "$MODE" == "apply" ]] || return 0
  "$@" || die "Polecenie nie powiodło się: $*"
}

# ------------------------------ WALIDACJA ------------------------------------
[[ $EUID -eq 0 ]] || die "Uruchom jako root."
command -v qm >/dev/null || die "Brak 'qm' – to nie wygląda na host Proxmox VE."
[[ "$BR" =~ ^[a-zA-Z0-9_]{1,15}$ ]] || die "Niepoprawna nazwa bridge'a: $BR"

if [[ -z "$VMID" ]]; then
  mapfile -t found < <(qm list | awk -v re="$VM_NAME_REGEX" \
    'NR>1 && tolower($2) ~ tolower(re) {print $1" "$2}')
  [[ ${#found[@]} -eq 0 ]] && die "Nie znalazłem VM pasującej do '$VM_NAME_REGEX'. Ustaw VMID."
  [[ ${#found[@]} -gt 1 ]] && die "Kilka VM pasuje do '$VM_NAME_REGEX': ${found[*]}. Ustaw VMID."
  VMID="${found[0]%% *}"
  info "VM routera (autodetekcja): ${found[0]}"
else
  qm config "$VMID" >/dev/null 2>&1 || die "VM $VMID nie istnieje."
  info "VM routera: $VMID"
fi

if ip link show "$BR" &>/dev/null && [[ ! -d "/sys/class/net/$BR/bridge" ]]; then
  die "'$BR' istnieje, ale nie jest bridge'em. Wybierz inną nazwę (BR=...)."
fi

# ------------------------------ STATUS ---------------------------------------
if [[ "$MODE" == "status" ]]; then
  echo; info "Bridge $BR:"
  bridge link 2>/dev/null | grep -w "master $BR" || warn "brak portów w $BR"
  echo; info "Karty VM $VMID na $BR:"
  qm config "$VMID" | grep -E "^net[0-9]+:.*bridge=$BR(,|$)" || warn "brak"
  exit 0
fi

# --------------------- 1. TELEFON NA USB (sysfs) -----------------------------
# Szukamy urządzeń USB, które wystawiają interfejs sieciowy (RNDIS/ECM/NCM).
# Działa także wtedy, gdy urządzenie jest przekazane do VM (deskryptory są
# nadal widoczne na hoście).
declare -A PH_PORT=()   # port -> "VID:PID"
for itf in /sys/bus/usb/devices/*:*; do
  [[ -r "$itf/bInterfaceClass" ]] || continue
  cls="$(cat "$itf/bInterfaceClass")/$(cat "$itf/bInterfaceSubClass" 2>/dev/null)"
  [[ "$cls" =~ $PHONE_USB_CLASSES ]] || continue
  dev="${itf%%:*}"; port="$(basename "$dev")"
  PH_PORT[$port]="$(cat "$dev/idVendor"):$(cat "$dev/idProduct")"
done

if [[ ${#PH_PORT[@]} -eq 0 ]]; then
  warn "Nie widzę telefonu z aktywnym tetheringiem USB."
  warn "Włącz w telefonie 'USB tethering' (i wyłącz Wi-Fi), potem uruchom ponownie."
  [[ "$MODE" == "apply" ]] && exit 1
else
  for p in "${!PH_PORT[@]}"; do ok "Telefon: port USB $p, ID ${PH_PORT[$p]}"; done
fi

# --------------------- 2. BRIDGE (trwały) ------------------------------------
IFACES=/etc/network/interfaces
if [[ "$MANAGE_IFACES" == "1" ]] && ! grep -qE "^iface[[:space:]]+$BR([[:space:]]|$)" "$IFACES"; then
  run cp "$IFACES" "$IFACES.bak-$(date +%F-%H%M%S)"
  info "${c_dim}+ dopisuję $BR do $IFACES${c_off}"
  if [[ "$MODE" == "apply" ]]; then
    printf '\nauto %s\niface %s inet manual\n\tbridge-ports none\n\tbridge-stp off\n\tbridge-fd 0\n# LTE z telefonu (lte-phone.sh)\n' \
      "$BR" "$BR" >> "$IFACES"
  fi
fi
if ! ip link show "$BR" &>/dev/null; then
  if [[ "$MANAGE_IFACES" == "1" ]]; then
    run ifup "$BR"
  else
    run ip link add "$BR" type bridge
    run ip link set "$BR" up
  fi
else
  ok "Bridge $BR istnieje"
fi

# --------------------- 3. ZDJĘCIE USB PASSTHROUGH TELEFONU -------------------
# Usuwamy z VM wyłącznie wpisy usbN wskazujące na telefon (po porcie lub VID).
while IFS= read -r line; do
  slot="${line%%:*}"; val="${line#*: }"
  for p in "${!PH_PORT[@]}"; do
    vid="${PH_PORT[$p]%%:*}"
    if [[ ",$val," == *",host=$p,"* || "$val" == *"host=$vid:"* ]]; then
      warn "Telefon jest przekazany do VM ($slot: $val) – zdejmuję passthrough"
      run qm set "$VMID" -delete "$slot"
      break
    fi
  done
done < <(qm config "$VMID" | grep -E '^usb[0-9]+:')

# --------------------- 4. INTERFEJS TELEFONU -> BRIDGE -----------------------
find_phone_ifaces() {
  local d drv
  for d in /sys/class/net/*; do
    drv="$(basename "$(readlink -f "$d/device/driver" 2>/dev/null)" 2>/dev/null)"
    [[ "$drv" =~ $PHONE_DRIVERS ]] && basename "$d"
  done
}

PHONE_IFS=()
for ((i = 0; i < WAIT_SECS; i++)); do
  mapfile -t PHONE_IFS < <(find_phone_ifaces)
  [[ ${#PHONE_IFS[@]} -gt 0 || "$MODE" == "plan" ]] && break
  sleep 1
done

if [[ ${#PHONE_IFS[@]} -eq 0 ]]; then
  if [[ "$MODE" == "plan" ]]; then
    info "Interfejs telefonu na hoście: jeszcze brak (pojawi się po zdjęciu passthrough / włączeniu tetheringu)"
  else
    die "Brak interfejsu telefonu na hoście po ${WAIT_SECS}s. Sprawdź tethering i kabel (dmesg | tail)."
  fi
fi

for ifc in "${PHONE_IFS[@]}"; do
  cur_master="$(basename "$(readlink -f "/sys/class/net/$ifc/master" 2>/dev/null)" 2>/dev/null)"
  if [[ "$cur_master" == "$BR" ]]; then
    ok "$ifc już jest w $BR"
  else
    run ip link set "$ifc" master "$BR"
  fi
  run ip link set "$ifc" up
done

# --------------------- 5. KARTA W VM NA BRIDGE'U -----------------------------
if qm config "$VMID" | grep -qE "^net[0-9]+:.*bridge=$BR(,|$)"; then
  ok "VM $VMID ma już kartę na $BR"
else
  added=0
  for n in $(seq 1 31); do
    if ! qm config "$VMID" | grep -q "^net$n:"; then
      run qm set "$VMID" -"net$n" "$NIC_MODEL,bridge=$BR"
      added=1; break
    fi
  done
  [[ $added -eq 1 ]] || die "Brak wolnego slotu netN w VM $VMID."
fi

# ------------------------------ KONIEC ---------------------------------------
echo
if [[ "$MODE" == "apply" ]]; then
  bridge link | grep -w "master $BR"
  ok "Gotowe. OPNsense powinien dostać IP z telefonu po DHCP na karcie z $BR."
else
  info "To był tylko plan. Wykonanie: $(basename "$0") --apply"
fi
