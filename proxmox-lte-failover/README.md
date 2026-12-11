# proxmox-lte-failover

Zapasowy WAN LTE z telefonu z Androidem (USB tethering) dla **OPNsense działającego jako VM na Proxmox VE**. Gdy padnie główny ISP, wpinasz telefon do hosta, uruchamiasz jeden skrypt, a OPNsense sam przełącza ruch na LTE. Gdy ISP wróci, ruch wraca na niego.

```
 ┌─────────┐  USB   ┌──────────────── Proxmox VE ────────────────┐
 │ telefon │───────▶│ enx<MAC> ──▶ vmbr9 ──▶ tap<VMID>i1          │
 │ (LTE)   │ tether │ (rndis_host)  (bridge)       │              │
 └─────────┘        │                              ▼              │
                    │                 ┌────── OPNsense VM ─────┐  │
                    │                 │ vtnet1 = LTE  (DHCP)   │  │
                    │                 │ WAN    = ISP  (DHCP)   │  │
                    │                 │ failover: WAN → LTE    │  │
                    │                 └────────────────────────┘  │
                    └─────────────────────────────────────────────┘
```

## Dlaczego tak, a nie USB passthrough do OPNsense?

Przekazanie telefonu przez USB passthrough prosto do OPNsense wydaje się prostsze, ale w praktyce często nie działa. Sterownik `urndis` we FreeBSD nie radzi sobie z nowszymi Androidami: `urndis0` podłącza się i odłącza w pętli, a `ue0` nigdy nie powstaje. Do tego Android po włączeniu tetheringu zmienia PID urządzenia i **przy każdym włączeniu losuje MAC**.

Linux na hoście (`rndis_host`, `cdc_ncm`, `cdc_ether`) obsługuje to bez problemu. OPNsense dostaje zwykłą, **stałą** kartę virtio, więc konfigurację w OPNsense robisz tylko raz, a zmienny interfejs `enx…` po stronie hosta obsługuje skrypt.

## Wymagania

- Proxmox VE (`qm`, `ifupdown2`, standardowe na PVE),
- OPNsense (lub pfSense) jako VM z kartą WAN do głównego ISP,
- telefon z Androidem i kabel USB **z liniami danych**.

## Instalacja

```bash
curl -fsSL -o /usr/local/sbin/lte-phone.sh \
  https://raw.githubusercontent.com/htomasz/own-tooling/main/proxmox-lte-failover/lte-phone.sh
chmod +x /usr/local/sbin/lte-phone.sh

# opcjonalnie – własna konfiguracja
curl -fsSL -o /etc/lte-phone.conf \
  https://raw.githubusercontent.com/htomasz/own-tooling/main/proxmox-lte-failover/lte-phone.conf.example
```

## Konfiguracja skryptu

Domyślne ustawienia zadziałają w większości przypadków. Wartości możesz zmienić w `/etc/lte-phone.conf` albo nadpisać zmienną środowiskową przy wywołaniu.

| Zmienna | Domyślnie | Opis |
|---|---|---|
| `VMID` | *(puste)* | ID VM z OPNsense. Gdy puste, skrypt szuka VM po nazwie. |
| `VM_NAME_REGEX` | `opnsense\|pfsense` | Regex do autodetekcji VM (wielkość liter bez znaczenia). |
| `BR` | `vmbr9` | Bridge dla LTE. Tworzony, jeśli nie istnieje. |
| `NIC_MODEL` | `virtio` | Model karty dodawanej do VM (`virtio` → `vtnetX`). |
| `WAIT_SECS` | `20` | Ile sekund czekać, aż host zobaczy interfejs telefonu. |
| `MANAGE_IFACES` | `1` | `1` = bridge zapisany na stałe w `/etc/network/interfaces`. |

Przykład: `VMID=105 BR=vmbr8 lte-phone.sh --apply`

## Użycie

```bash
lte-phone.sh            # PLAN – pokazuje, co zrobi, niczego nie zmienia
lte-phone.sh --apply    # wykonanie
lte-phone.sh --status   # co jest w bridge'u i jaka karta VM na nim wisi
```

Przy pierwszym uruchomieniu zawsze najpierw puść plan i go przeczytaj.

### Co robi `--apply`

1. Znajduje telefon w trybie tetheringu (po klasie interfejsu USB RNDIS/ECM/NCM, a nie po producencie).
2. Tworzy bridge `vmbr9` bez portów fizycznych i dopisuje go do `/etc/network/interfaces`. Wcześniej robi kopię zapasową tego pliku i podnosi tylko ten bridge (`ifup vmbr9`), **bez** `ifreload -a`.
3. Jeśli telefon był przekazany do VM przez USB passthrough, zdejmuje **tylko ten jeden** wpis `usbN`.
4. Czeka na interfejs telefonu na hoście (po sterowniku) i podpina go do bridge'a.
5. Jeśli VM nie ma jeszcze karty na tym bridge'u, dodaje ją w pierwszym wolnym slocie `netN` (hotplug, bez restartu VM).

Skrypt nie dotyka `vmbr0`, istniejących kart VM ani passthrough innych urządzeń. Można go uruchamiać wielokrotnie: rzeczy, które już są zrobione, pomija.

## Konfiguracja OPNsense (jednorazowo)

> Kroki zakładają, że skrypt raz już przeszedł z `--apply`, czyli VM ma nową kartę (np. `net1` → w OPNsense `vtnet1`).

### 1. Przypisanie interfejsu

**Interfaces → Assignments**

- Dodaj nowe urządzenie `vtnetX`. To ten, który **nie** jest przypisany do LAN ani WAN, a jego MAC jest taki sam jak MAC karty `netN` w Proxmoxie (PVE generuje MAC z prefiksem `BC:24:11`).
- Nadaj mu opis, np. `LTE`, i zapisz (**Save** na dole strony).

> **Uwaga:** nie wybieraj karty, która jest już przypisana do LAN lub WAN. DHCP-klient na LAN-ie może położyć sieć.

Jeśli masz już interfejs LTE z wcześniejszych prób (np. na `ue0`), nie twórz nowego. W jego ustawieniach zmień tylko **Device** na `vtnetX`. Brama, NAT i reguły zostają, bo są przypisane do interfejsu (`optN`), a nie do urządzenia.

### 2. Ustawienia interfejsu LTE

**Interfaces → [LTE]**

- **Enable**: włączone,
- **IPv4 Configuration Type**: `DHCP`,
- **IPv6 Configuration Type**: `None` (chyba że operator daje IPv6 przez tethering),
- **Block private networks**: wyłączone. Telefon rozdaje adresy prywatne (np. `10.x`), a bramą jest telefon,
- **Save** → **Apply changes**.

Po chwili w **Interfaces → Overview** interfejs LTE powinien mieć IP od telefonu.

### 3. Bramy i failover

**System → Gateways → Configuration**

| Brama | Priority | Monitor IP |
|---|---|---|
| `WAN_DHCP` (główny ISP) | niższa liczba, np. `10` lub `254` | `1.1.1.1` |
| `LTE_DHCP` | wyższa liczba, np. `20` lub `255` | `8.8.4.4` |

- **Mniejsza liczba wygrywa.** Ważna jest kolejność, a nie same wartości.
- **Monitor IP musi być inny dla każdej bramy.** OPNsense dodaje trasę statyczną do monitor IP przez daną bramę.
- Monitoringu (dpinger) nie wyłączaj, bo na jego podstawie OPNsense wykrywa awarię.

**System → Settings → General**

- zaznacz **Allow default gateway switching**.

Od tej pory, gdy brama WAN przestanie odpowiadać, OPNsense przełączy bramę domyślną na LTE, a gdy WAN wróci, przełączy z powrotem.

> Alternatywa dla bardziej złożonych układów (np. wiele LAN-ów, policy routing): **System → Gateways → Group** z WAN jako Tier 1 i LTE jako Tier 2, z bramą ustawioną w regułach LAN. Do prostego failoveru wystarczy gateway switching.

### 4. NAT

**Firewall → NAT → Outbound**

- w trybie **Automatic** nic nie robisz, reguła dla LTE powstanie sama,
- w trybie **Hybrid/Manual** dodaj regułę outbound NAT na interfejsie LTE dla sieci LAN.

### 5. DNS

Jeśli OPNsense (Unbound) albo AdGuard używa forwarderów przypiętych do bramy WAN, przy awarii DNS przestanie działać mimo działającego LTE. Najprościej użyć forwarderów bez przypisanej bramy albo rekursji.

## Procedura przy awarii ISP

1. **Telefon:** wyłącz **Wi-Fi**, wepnij kabel do hosta i wybierz **USB tethering**.
2. **Host:** `lte-phone.sh --apply`
3. **OPNsense:** nic nie robisz. Interfejs LTE dostaje IP, a failover przełącza ruch.
4. **Sprawdzenie** z komputera w LAN: `curl ifconfig.me` powinien pokazać IP operatora komórkowego.
5. **Gdy ISP wróci:** ruch wraca sam, telefon możesz odpiąć.

> **Wi-Fi w telefonie musi być wyłączone.** Android przy tetheringu udostępnia aktywne połączenie. Gdy telefon jest podpięty do domowego Wi-Fi, ruch idzie w pętli: OPNsense → telefon → Wi-Fi → ten sam OPNsense i padnięty ISP.

**Wskazówka:** w telefonie w *Opcjach programisty* ustaw **Domyślna konfiguracja USB → Tethering USB**. Wtedy po wpięciu kabla tethering włączy się sam.

## Test failoveru (bez wyciągania kabla)

1. Podłącz telefon i uruchom `lte-phone.sh --apply`. Brama `LTE_DHCP` powinna być zielona.
2. **System → Gateways → Configuration** → edytuj `WAN_DHCP` → zaznacz **Mark Gateway as Down** → Save.
3. Z LAN-u: `curl ifconfig.me` powinien pokazać IP operatora komórkowego.
4. Odznacz **Mark Gateway as Down** i sprawdź, że `curl ifconfig.me` znowu pokazuje IP od ISP.

## Rozwiązywanie problemów

| Objaw | Przyczyna / rozwiązanie |
|---|---|
| Skrypt: „Nie widzę telefonu z aktywnym tetheringiem” | Tethering wyłączony albo kabel tylko do ładowania. Włącz USB tethering. |
| Brama LTE ma status `defunct` / brak IP | Interfejs nie dostał DHCP. W konsoli OPNsense: `configctl interface reconfigure optN`. Sam `dhclient vtnetX` daje IP, ale nie rejestruje bramy. |
| Brama ma IP, ale 100% loss | Monitoring trzyma stary stan: `pluginctl -s dpinger restart`. |
| `tcpdump -eni vmbr9 port 67 or port 68` pokazuje tylko DISCOVER, bez OFFER | Tethering po stronie telefonu „umarł”, choć interfejs na hoście jest UP. Często widać to też jako `TX errors` w `ip -s link`. Wyjmij i włóż kabel, włącz tethering, uruchom skrypt ponownie. |
| W polu Device interfejsu LTE dalej jest stare urządzenie | Zmiana w Assignments nie została zapisana: **Save** na dole strony, potem **Apply**. |
| Ruch nie przełącza się na LTE | Sprawdź **Allow default gateway switching**, kolejność priorytetów i czy monitor IP są różne. |

Przydatne polecenia:

```bash
# host
lte-phone.sh --status
ip -s link show <iface_telefonu>
tcpdump -eni vmbr9 port 67 or port 68
dmesg | grep -iE 'rndis|cdc|usb' | tail
```

```sh
# OPNsense (konsola, opcja 8)
ifconfig vtnet1
ping -S <IP_LTE> 8.8.4.4
cat /tmp/vtnet1_router
```

## Automatyczne uruchamianie po wpięciu (opcjonalnie, nietestowane)

Reguła udev, która odpala skrypt, gdy pojawi się interfejs telefonu:

```bash
cat > /etc/udev/rules.d/90-lte-phone.rules <<'EOF'
ACTION=="add", SUBSYSTEM=="net", DRIVERS=="rndis_host|cdc_ncm|cdc_ether", \
  RUN+="/usr/bin/systemd-run --no-block /usr/local/sbin/lte-phone.sh --apply"
EOF
udevadm control --reload
```

`systemd-run` jest potrzebny, bo udev zabija długie procesy uruchomione bezpośrednio z reguły. Logi znajdziesz w `journalctl -u 'run-*'`.

## Wycofanie zmian

```bash
qm set <VMID> -delete netN                # karta LTE w VM
ifdown vmbr9
cp /etc/network/interfaces.bak-<data> /etc/network/interfaces
# w OPNsense: usuń przypisanie interfejsu LTE i bramę LTE_DHCP
```
