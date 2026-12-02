# Kristi — original SPIKE illustration

Supplied by the owner on2026-10-08 for this promo. Local file `kristi-spike-original.png` is a byte-for-byte copy of the supplied `IMG_1153.PNG`,3072×3072 RGBA. SHA-256: `7a8335de62c0380fc5d69acdd810700b403c37472ab1a5ae3a83fbc02b52d16b`.

The PNG is already transparent. Its hidden RGB pixels extend beyond the visible alpha, so a preview that ignores alpha shows thicker letters. FFmpeg and Canvas decode the same alpha. The montage respects it; no redraw, background removal or generative replacement. Five in-memory masks partition the visible coloured pixels to animate the letters; the archived PNG stays intact.

`live.mjs --kristi` and `--outro` read this file by default. The v03 ending adds stroke-following raster masks inside the laptop display; their order is editorial, not the original brush history. The finished lettering uses the exact original pixels. Set `SPIKE_PROMO_ART` to its absolute path when stored elsewhere. The illustration itself stays local/ignored; this guide is part of the source selection. Kristi's artwork is separate from the application's MIT code licence. No upload or licence grant is implied by this local draft.
