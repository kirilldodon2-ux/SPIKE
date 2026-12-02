#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
if [[ "${1:-}" != --mux-only ]]; then
    node render.mjs
    python3 sound.py
fi
ffmpeg_path="${SPIKE_FFMPEG:-/opt/homebrew/bin/ffmpeg}"
"$ffmpeg_path" -hide_banner -loglevel warning -y -i output/spike-promo-video.mp4 -i output/sound.wav \
 -map 0:v:0 -map 1:a:0 -c:v copy -c:a aac -b:a 160k -t 10 -movflags +faststart output/SPIKE-promo-10s-v02.mp4
"$ffmpeg_path" -hide_banner -loglevel error -i output/SPIKE-promo-10s-v02.mp4 -f null -
"$ffmpeg_path" -hide_banner -loglevel error -y -i output/SPIKE-promo-10s-v02.mp4 \
 -vf 'fps=2,scale=480:270,tile=5x4' -frames:v 1 output/contact-sheet.png
ffprobe_path="${SPIKE_FFPROBE:-${ffmpeg_path:h}/ffprobe}"
"$ffprobe_path" -v error -show_entries format=duration,size:stream=index,codec_name,width,height,r_frame_rate,nb_frames,sample_rate,channels \
 -of json output/SPIKE-promo-10s-v02.mp4 > output/metadata.json
print -- "Готово: $PWD/output/SPIKE-promo-10s-v02.mp4"
