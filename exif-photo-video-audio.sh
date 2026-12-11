#!/bin/bash
# exif-photo-video-audio.sh — porządkuje zdjęcia, filmy i nagrania audio
# do struktury RRRR/MM/DD wg daty z EXIF (kopiuje, deduplikuje po SHA-256).
# Wymaga: exiftool, parallel, imagemagick (convert), opcjonalnie heif-convert.

# ============================ KONFIGURACJA ===================================
HOME_DIR="/home/[twoj_home]"            # <-- jedyne miejsce do zmiany

SOURCE_DIR="$HOME_DIR"                  # gdzie szukać plików
SYNC_DIR="$HOME_DIR/SYNC"               # katalog synchronizacji z telefonu
TARGET_BASE="$HOME_DIR/IMG_MIG"         # katalog docelowy (pomijany przy szukaniu)
IMG_TARGET="$TARGET_BASE/IMG"
VID_TARGET="$TARGET_BASE/VID"
AUDIO_TARGET="$TARGET_BASE/AAC"

# Katalogi usuwane przed sortowaniem (śmieci z WhatsAppa, miniatury)
CLEANUP_DIRS=(
    "$SYNC_DIR/com.whatsapp/WhatsApp/Media/WhatsApp Documents"
    "$SYNC_DIR/com.whatsapp/WhatsApp/Media/WhatsApp Animated Gifs"
    "$SYNC_DIR/.thumbnails"
)

IMG_EXTENSIONS="jpg jpeg png heic heif tiff tif bmp"
VID_EXTENSIONS="mp4 mov m4v 3gp 3g2 mkv webm ts mts m2ts avi hevc flv ogv ogg"
AUDIO_EXTENSIONS="aac amr"

MIN_SIZE=1024                           # pliki mniejsze (bajty) są pomijane
JOBS="$(nproc)"                         # liczba równoległych zadań
EXIF_LOG="/tmp/exiftool_warn.log"       # ostrzeżenia exiftool
# =============================================================================

# Zabezpieczenie: bez poprawnego HOME_DIR nie ruszamy rm -rf
if [[ "$HOME_DIR" == *"[twoj_home]"* || ! -d "$HOME_DIR" ]]; then
    echo "Ustaw HOME_DIR na górze skryptu (teraz: $HOME_DIR)."
    exit 1
fi

for d in "${CLEANUP_DIRS[@]}"; do
    [[ "$d" == "$SYNC_DIR"/* ]] && rm -rf -- "$d"
done

# Zmienne używane w funkcjach uruchamianych przez parallel
export MIN_SIZE EXIF_LOG

move_photo() {
    file="$1"
    img_base="$2"
    ext="${file##*.}"
    ext="${ext,,}"

    if [[ "$(basename "$file")" == .pending-* ]]; then return; fi
    if [ ! -s "$file" ] || [ "$(stat -c%s "$file")" -lt "$MIN_SIZE" ]; then return; fi

    datetime_full=$(exiftool -s3 -d "%Y%m%d_%H%M" -DateTimeOriginal -CreateDate -MediaCreateDate -FileModifyDate "$file" 2>>"$EXIF_LOG" | grep -E '^[0-9]{8}_[0-9]{4}$' | head -1)
    [ -z "$datetime_full" ] && datetime_full=$(date -r "$file" +"%Y%m%d_%H%M")

    yyyy="${datetime_full:0:4}"
    mm="${datetime_full:4:2}"
    dd="${datetime_full:6:2}"

    target_dir="$img_base/$yyyy/$mm/$dd"
    mkdir -p "$target_dir"
    base_name="$datetime_full"
    target_file="$target_dir/${base_name}.jpg"

    tmpfile=""
    src_sha=""

    if [[ "$ext" == "heic" || "$ext" == "heif" ]]; then
        tmpfile=$(mktemp --suffix=.jpg)
        if command -v heif-convert >/dev/null 2>&1; then
            heif-convert "$file" "$tmpfile" >/dev/null 2>&1
        else
            convert "$file" -quality 100 "$tmpfile" >/dev/null 2>&1
        fi
        src_sha=$(sha256sum "$tmpfile" | cut -d' ' -f1)
    elif [[ "$ext" != "jpg" && "$ext" != "jpeg" ]]; then
        tmpfile=$(mktemp --suffix=.jpg)
        convert "$file" -quality 100 "$tmpfile" >/dev/null 2>&1
        src_sha=$(sha256sum "$tmpfile" | cut -d' ' -f1)
    else
        src_sha=$(sha256sum "$file" | cut -d' ' -f1)
    fi

    counter=0
    check_file="$target_file"
    while [ -e "$check_file" ]; do
        target_sha=$(sha256sum "$check_file" | cut -d' ' -f1)
        if [ "$src_sha" == "$target_sha" ]; then
            break
        else
            ((counter++))
            check_file="$target_dir/${base_name}_$counter.jpg"
        fi
    done

    if [ -n "$tmpfile" ]; then
        mv "$tmpfile" "$check_file"
    else
        cp "$file" "$check_file"
    fi
}

move_video() {
    file="$1"
    vid_base="$2"
    ext="${file##*.}"
    ext="${ext,,}"

    if [[ "$(basename "$file")" == .pending-* ]]; then return; fi
    if [ ! -s "$file" ] || [ "$(stat -c%s "$file")" -lt "$MIN_SIZE" ]; then return; fi

    datetime_full=$(exiftool -s3 -d "%Y%m%d_%H%M" -DateTimeOriginal -CreateDate -MediaCreateDate "$file" 2>>"$EXIF_LOG" | grep -E '^[0-9]{8}_[0-9]{4}$' | head -1)
    [ -z "$datetime_full" ] && datetime_full=$(date -r "$file" +"%Y%m%d_%H%M")

    yyyy="${datetime_full:0:4}"
    mm="${datetime_full:4:2}"
    dd=$(exiftool -s3 -d "%d" -DateTimeOriginal -CreateDate -MediaCreateDate "$file" 2>>"$EXIF_LOG" | grep -E '^[0-9]{2}$' | head -1)
    [ -z "$dd" ] && dd=$(date -r "$file" +"%d")

    target_dir="$vid_base/$yyyy/$mm/$dd"
    mkdir -p "$target_dir"
    base_name="$datetime_full"
    target_file="$target_dir/${base_name}.${ext}"

    src_sha=$(sha256sum "$file" | cut -d' ' -f1)

    counter=0
    check_file="$target_file"
    while [ -e "$check_file" ]; do
        target_sha=$(sha256sum "$check_file" | cut -d' ' -f1)
        if [ "$src_sha" == "$target_sha" ]; then
            break
        else
            ((counter++))
            check_file="$target_dir/${base_name}_$counter.${ext}"
        fi
    done

    cp "$file" "$check_file"
}

move_audio() {
    file="$1"
    audio_base="$2"
    filename="$(basename "$file")"

    if [[ "$(basename "$file")" == .pending-* ]]; then return; fi
    if [ ! -s "$file" ] || [ "$(stat -c%s "$file")" -lt "$MIN_SIZE" ]; then return; fi

    mkdir -p "$audio_base"
    target_file="$audio_base/$filename"

    src_sha=$(sha256sum "$file" | cut -d' ' -f1)

    counter=0
    check_file="$target_file"
    while [ -e "$check_file" ]; do
        target_sha=$(sha256sum "$check_file" | cut -d' ' -f1)
        if [ "$src_sha" == "$target_sha" ]; then
            break
        else
            ((counter++))
            base="${filename%.*}"
            ext="${filename##*.}"
            check_file="$audio_base/${base}_$counter.$ext"
        fi
    done

    cp "$file" "$check_file"
}

export -f move_photo move_video move_audio

# Zbierz listę plików do tablicy
find_expr=()
for ext in $IMG_EXTENSIONS $VID_EXTENSIONS $AUDIO_EXTENSIONS; do
    find_expr+=( -iname "*.${ext}" -o )
done
unset 'find_expr[${#find_expr[@]}-1]'

# Katalog docelowy jest pomijany, żeby nie przetwarzać już posortowanych plików
mapfile -d '' files < <(find "$SOURCE_DIR" -path "$TARGET_BASE" -prune -o -type f \( "${find_expr[@]}" \) -print0)

total_files=${#files[@]}
if (( total_files == 0 )); then
    echo "Nie znaleziono plików do przetworzenia w katalogu $SOURCE_DIR"
    exit 0
fi

# PRZYPISZ pliki do oddzielnych tablic wg rozszerzenia
img_files=()
vid_files=()
audio_files=()
for file in "${files[@]}"; do
    ext="${file##*.}"
    ext="${ext,,}"
    if [[ " $IMG_EXTENSIONS " == *" $ext "* ]]; then
        img_files+=("$file")
    elif [[ " $VID_EXTENSIONS " == *" $ext "* ]]; then
        vid_files+=("$file")
    elif [[ " $AUDIO_EXTENSIONS " == *" $ext "* ]]; then
        audio_files+=("$file")
    fi
done

# Wykonaj równolegle właściwe operacje:
if (( ${#img_files[@]} )); then
    parallel --bar -j "$JOBS" move_photo {} "$IMG_TARGET" ::: "${img_files[@]}"
fi

if (( ${#vid_files[@]} )); then
    parallel --bar -j "$JOBS" move_video {} "$VID_TARGET" ::: "${vid_files[@]}"
fi

if (( ${#audio_files[@]} )); then
    parallel --bar -j "$JOBS" move_audio {} "$AUDIO_TARGET" ::: "${audio_files[@]}"
fi

echo "Operacja zakończona."
