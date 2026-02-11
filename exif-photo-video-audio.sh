#!/bin/bash

rm -rf "/home/[twoj_home]/SYNC/com.whatsapp/WhatsApp/Media/WhatsApp Documents/"
rm -rf "/home/[twoj_home]/SYNC/com.whatsapp/WhatsApp/Media/WhatsApp Animated Gifs"
rm -rf "/home/[twoj_home]/SYNC/.thumbnails/"

source_dir="/home/[twoj_home]"
img_target_base="/home/[twoj_home]/IMG_MIG/IMG"
vid_target_base="/home/[twoj_home]/IMG_MIG/VID"
audio_target_base="/home/[twoj_home]/IMG_MIG/AAC"

img_extensions="jpg jpeg png heic heif tiff tif bmp"
vid_extensions="mp4 mov m4v 3gp 3g2 mkv webm ts mts m2ts avi hevc flv ogv ogg"
audio_extensions="aac amr"

move_photo() {
    file="$1"
    img_base="$2"
    ext="${file##*.}"
    ext="${ext,,}"

    if [[ "$(basename "$file")" == .pending-* ]]; then return; fi
    if [ ! -s "$file" ] || [ $(stat -c%s "$file") -lt 1024 ]; then return; fi

    datetime_full=$(exiftool -s3 -d "%Y%m%d_%H%M" -DateTimeOriginal -CreateDate -MediaCreateDate -FileModifyDate "$file" 2>>/tmp/exiftool_warn.log | grep -E '^[0-9]{8}_[0-9]{4}$' | head -1)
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
    if [ ! -s "$file" ] || [ $(stat -c%s "$file") -lt 1024 ]; then return; fi

    datetime_full=$(exiftool -s3 -d "%Y%m%d_%H%M" -DateTimeOriginal -CreateDate -MediaCreateDate "$file" 2>>/tmp/exiftool_warn.log | grep -E '^[0-9]{8}_[0-9]{4}$' | head -1)
    [ -z "$datetime_full" ] && datetime_full=$(date -r "$file" +"%Y%m%d_%H%M")

    yyyy="${datetime_full:0:4}"
    mm="${datetime_full:4:2}"
    dd=$(exiftool -s3 -d "%d" -DateTimeOriginal -CreateDate -MediaCreateDate "$file" 2>>/tmp/exiftool_warn.log | grep -E '^[0-9]{2}$' | head -1)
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
    if [ ! -s "$file" ] || [ $(stat -c%s "$file") -lt 1024 ]; then return; fi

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
for ext in $img_extensions $vid_extensions $audio_extensions; do
    find_expr+=( -iname "*.${ext}" -o )
done
unset 'find_expr[${#find_expr[@]}-1]'

mapfile -d '' files < <(find "$source_dir" -type f \( "${find_expr[@]}" \) -print0)

total_files=${#files[@]}
if (( total_files == 0 )); then
    echo "Nie znaleziono plików do przetworzenia w katalogu $source_dir"
    exit 0
fi

# PRZYPISZ pliki do oddzielnych tablic wg rozszerzenia
img_files=()
vid_files=()
audio_files=()
for file in "${files[@]}"; do
    ext="${file##*.}"
    ext="${ext,,}"
    if [[ " $img_extensions " == *" $ext "* ]]; then
        img_files+=("$file")
    elif [[ " $vid_extensions " == *" $ext "* ]]; then
        vid_files+=("$file")
    elif [[ " $audio_extensions " == *" $ext "* ]]; then
        audio_files+=("$file")
    fi
done

# Wykonaj równolegle właściwe operacje:
if (( ${#img_files[@]} )); then
    parallel --bar -j "$(nproc)" move_photo {} "$img_target_base" ::: "${img_files[@]}"
fi

if (( ${#vid_files[@]} )); then
    parallel --bar -j "$(nproc)" move_video {} "$vid_target_base" ::: "${vid_files[@]}"
fi

if (( ${#audio_files[@]} )); then
    parallel --bar -j "$(nproc)" move_audio {} "$audio_target_base" ::: "${audio_files[@]}"
fi

echo "Operacja zakończona."
