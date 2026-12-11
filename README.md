# own-tooling

Zbiór małych narzędzi i skryptów do homelaba i codziennej pracy z Linuxem. Każde narzędzie działa samodzielnie i nie ma zależności od reszty repozytorium.

| Narzędzie | Typ | Do czego |
|---|---|---|
| [`proxmox-lte-failover/`](proxmox-lte-failover/) | Bash · Proxmox VE + OPNsense | Zapasowy WAN LTE z telefonu (USB tethering) z automatycznym failoverem w OPNsense |
| [`fdc.sh`](fdc.sh) | Bash · root | Raport stanu dysków z SMART: zdrowie, czas pracy, zapisy, przeniesione sektory (SATA i NVMe) |
| [`youtube-forwarder-tampermonkey.js`](youtube-forwarder-tampermonkey.js) | Userscript · Tampermonkey | Przekierowuje filmy z `youtube.com` na `yout-ube.com` (także przy nawigacji w SPA) |

---

## proxmox-lte-failover

Gdy padnie główny ISP: wpinasz telefon do hosta Proxmox, uruchamiasz `lte-phone.sh --apply`, a OPNsense sam przełącza ruch na LTE. Telefon zostaje na hoście, a OPNsense dostaje stałą kartę virtio, więc konfigurację OPNsense robisz tylko raz. Skrypt jest konfigurowalny (`VMID`, bridge, model karty), sam wykrywa VM z OPNsense i domyślnie działa w trybie planu.

Pełny opis, konfiguracja OPNsense krok po kroku i rozwiązywanie problemów: **[proxmox-lte-failover/README.md](proxmox-lte-failover/README.md)**

```bash
lte-phone.sh            # plan (dry-run)
lte-phone.sh --apply    # wykonanie
```

## fdc.sh

Czytelny raport z `smartctl` dla wszystkich fizycznych dysków (pomija `zram`, `loop`, `fd`). Pokazuje model, numer seryjny, czas pracy, pozostałe zdrowie, ilość zapisanych danych i przeniesione sektory albo krytyczne ostrzeżenia NVMe.

```bash
sudo ./fdc.sh
```

Wymaga: `smartmontools`.

## youtube-forwarder-tampermonkey.js

Userscript do Tampermonkey/Violentmonkey. Przy otwarciu filmu (`/watch?v=`) przekierowuje na `yout-ube.com`. Obsługuje też kliknięcia w miniatury dzięki nasłuchiwaniu `yt-navigate-finish`.

Instalacja: Tampermonkey → *Create a new script* → wklej zawartość pliku → zapisz.
