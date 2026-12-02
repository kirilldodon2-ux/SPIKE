#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
ffmpeg_path="${SPIKE_FFMPEG:-/opt/homebrew/bin/ffmpeg}"
ffprobe_path="${SPIKE_FFPROBE:-${ffmpeg_path:h}/ffprobe}"
node_path="${SPIKE_NODE:-/opt/homebrew/opt/node@20/bin/node}"
source_movie="${SPIKE_PROMO_SOURCE:-/Users/kirilldodon/Desktop/Запись экрана — 2026-10-07 в 21.23.16.mov}"
source_output="$PWD/output/live-study"
study_output="$source_output"
duration=15
final_name=SPIKE-welcome-live-v01.mp4
render_args=()
stills=0
mux_only=0
ending=0
caption_language=""
for arg in "$@"; do
    case "$arg" in
        --kristi) render_args+=(--kristi); study_output="$PWD/output/live-kristi"; duration=18; final_name=SPIKE-welcome-kristi-v02.mp4 ;;
        --outro) ending=1 ;;
        --captions-en) caption_language=en ;;
        --captions-ru) caption_language=ru ;;
        --stills) stills=1 ;;
        --mux-only) mux_only=1 ;;
        *) print -u2 -- "Unknown option: $arg"; exit 1 ;;
    esac
done
if (( ending )); then
    render_args+=(--kristi --outro)
    study_output="$PWD/output/live-kristi-outro"
    duration=18
    final_name=SPIKE-welcome-kristi-v03.mp4
fi
if [[ -n "$caption_language" ]]; then
    render_args=("--captions-$caption_language")
    study_output="$PWD/output/live-final-$caption_language"
    duration=18
    final_name="SPIKE-promo-$caption_language-v04.mp4"
fi
mkdir -p "$study_output"
mkdir -p "$source_output"
if (( ! mux_only )); then
    if [[ -n "$caption_language" ]]; then
        [[ -f "$PWD/output/live-kristi-outro/SPIKE-welcome-kristi-v03.mp4" ]] || { print -u2 -- "Render the approved --outro base first."; exit 1; }
        if (( stills )); then
            "$node_path" live.mjs "${render_args[@]}" --stills
            exit 0
        fi
        "$node_path" live.mjs "${render_args[@]}"
    else
    [[ -f "$source_movie" ]] || { print -u2 -- "Source recording is missing: $source_movie"; exit 1; }
    # source-0 is also the quiet wallpaper base used to extend this partial capture.
    "$ffmpeg_path" -hide_banner -loglevel error -y -ss 0.4 -i "$source_movie" -frames:v 1 "$source_output/source-0.png"
    clips=('open:0.35:3.10' 'deep:22.70:2.25' 'colour:25.80:1.25' 'visual:66.00:2.70' 'mirror:10.05:2.10' 'close:80.60:0.95')
    if (( ${#render_args} )); then clips+=('deep-clean:23.50:2.25' 'identity:52.25:2.00'); fi
    for spec in "${clips[@]}"; do
        parts=("${(@s/:/)spec}")
        mkdir -p "$source_output/frames/${parts[1]}"
        "$ffmpeg_path" -hide_banner -loglevel error -y -ss "${parts[2]}" -i "$source_movie" -t "${parts[3]}" \
            -an -vf fps=60 -q:v 2 "$source_output/frames/${parts[1]}/%05d.jpg"
    done
    if (( stills )); then
        "$node_path" live.mjs "${render_args[@]}" --stills
        exit 0
    fi
    "$node_path" live.mjs "${render_args[@]}"
    if (( ending )); then
        # Keep the approved v02 audio unchanged for this final-scene-only edit.
        cp "$PWD/output/live-kristi/sound.wav" "$study_output/sound.wav"
    else
        python3 sound.py --live "${render_args[@]}"
    fi
    fi
fi
if [[ -n "$caption_language" ]]; then
    # Caption-only alpha layer; v03 native picture/timing and AAC stream are reused.
    "$ffmpeg_path" -hide_banner -loglevel warning -y \
        -i "$PWD/output/live-kristi-outro/SPIKE-welcome-kristi-v03.mp4" -i "$study_output/captions.mov" \
        -filter_complex '[0:v][1:v]overlay=0:0:format=auto,format=yuv420p[v]' \
        -map '[v]' -map 0:a:0 -c:v libx264 -preset fast -crf 18 -c:a copy -t "$duration" \
        -movflags +faststart "$study_output/$final_name"
else
"$ffmpeg_path" -hide_banner -loglevel warning -y -i "$study_output/silent.mp4" -i "$study_output/sound.wav" \
    -map 0:v:0 -map 1:a:0 -c:v copy -c:a aac -b:a 160k -t "$duration" -movflags +faststart "$study_output/$final_name"
fi
"$ffmpeg_path" -hide_banner -loglevel error -i "$study_output/$final_name" -f null -
"$ffmpeg_path" -hide_banner -loglevel error -y -i "$study_output/$final_name" \
    -vf "fps=2,scale=480:270,tile=6x$((duration/3))" -frames:v 1 "$study_output/contact-sheet.png"
"$ffprobe_path" -v error -show_entries format=duration,size:stream=index,codec_name,width,height,r_frame_rate,nb_frames,sample_rate,channels \
    -of json "$study_output/$final_name" > "$study_output/metadata.json"
print -- "Готово: $study_output/$final_name"
