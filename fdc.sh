#!/bin/bash

if [[ $EUID -ne 0 ]]; then
   echo "Ten skrypt musi być uruchomiony z uprawnieniami root (sudo)."
   exit 1
fi

echo -e "================================================================"
echo -e "       RAPORT ZUŻYCIA I STANU DYSKÓW (SMART INTERPRETER)        "
echo -e "================================================================\n"

# Filtrujemy tylko fizyczne dyski, pomijając zram, loop i fd
DISKS=$(lsblk -dno NAME,TYPE | awk '$2=="disk" && $1 !~ /zram|loop|fd/ {print "/dev/"$1}')

for DISK in $DISKS; do
    echo -e "--- DYSK: \033[1;34m$DISK\033[0m ---"
    
    SMART_DATA=$(smartctl -a "$DISK" 2>/dev/null)
    if [[ $? -ne 0 ]]; then
        echo "Błąd: Nie można pobrać danych SMART dla $DISK"
        continue
    fi

    MODEL=$(echo "$SMART_DATA" | grep -i "Device Model:\|Model Number:" | awk -F: '{print $2}' | xargs)
    SERIAL=$(echo "$SMART_DATA" | grep -i "Serial Number:" | awk -F: '{print $2}' | xargs)
    HOURS=$(echo "$SMART_DATA" | grep -i "Power_On_Hours\|Power On Hours" | awk '{print $NF}' | tr -d ',')

    # Inicjalizacja zmiennych
    HEALTH_PERC="N/A"
    WRITES="N/A"
    REALLOC=0

    if [[ "$DISK" == *"nvme"* ]]; then
        # LOGIKA DLA NVMe
        USED_PERC=$(echo "$SMART_DATA" | grep -i "Percentage Used:" | awk '{print $3}' | tr -d '%')
        if [[ -n "$USED_PERC" ]]; then
            HEALTH_PERC=$((100 - USED_PERC))
        fi
        WRITES=$(echo "$SMART_DATA" | grep -i "Data Units Written:" | awk -F'[' '{print $2}' | tr -d ']')
        # NVMe nie raportuje klasycznych Reallocated Sectors w ten sam sposób
        REALLOC_RAW=$(echo "$SMART_DATA" | grep -i "Critical Warning:" | awk '{print $3}')
        REALLOC_MSG="NVMe Health OK"
        [[ "$REALLOC_RAW" != "0x00" ]] && REALLOC_MSG="Critical Warning: $REALLOC_RAW"
    else
        # LOGIKA DLA SATA
        HEALTH_PERC=$(echo "$SMART_DATA" | grep "Media_Wearout_Indicator" | awk '{print $4}')
        [[ -z "$HEALTH_PERC" ]] && HEALTH_PERC=$(echo "$SMART_DATA" | grep "Remaining_Lifetime_Perc" | awk '{print $4}')
        
        WRITES_RAW=$(echo "$SMART_DATA" | grep -i "Host_Writes_GiB\|Total_LBAs_Written" | awk '{print $NF}')
        [[ -n "$WRITES_RAW" ]] && WRITES="$WRITES_RAW GiB"
        
        REALLOC=$(echo "$SMART_DATA" | grep "Reallocated_Sector_Ct" | awk '{print $10}')
        [[ -z "$REALLOC" ]] && REALLOC=0
        REALLOC_MSG="$REALLOC"
    fi

    echo "Model: $MODEL ($SERIAL)"
    echo "Czas pracy: $HOURS h"
    echo "Stan zdrowia (pozostało): $HEALTH_PERC%"
    echo "Sektory przeniesione / Błędy: $REALLOC_MSG"
    echo "Suma zapisów: $WRITES"
    
    # Interpretacja statusu
    if [[ "$HEALTH_PERC" != "N/A" && "$HEALTH_PERC" -lt 10 ]]; then
        echo -e "\033[0;31mSTATUS: KRYTYCZNY - Dysk zużyty!\033[0m"
    elif [[ "$REALLOC" -gt 0 ]]; then
        echo -e "\033[0;33mSTATUS: OSTRZEŻENIE - Wykryto uszkodzone sektory.\033[0m"
    else
        echo -e "\033[0;32mSTATUS: DOBRY\033[0m"
    fi
    echo -e "----------------------------------------------------------------\n"
done
