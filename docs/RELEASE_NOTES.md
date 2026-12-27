# SPIKE 0.1.0 — installation preview

Public installation preview `v0.1.0-preview.8`, app version 0.1.0, build 8. SPIKE’s own code and documentation use MIT. [Download this preview](https://github.com/kirilldodon2-ux/SPIKE/releases/tag/v0.1.0-preview.8).

## Changed in preview.8 · press play

- **Five new visuals.** Press, Fall and Collage are set from the track's own title, artist and album. Sand and Drops draw with the sound. Colours come from the cover. Flow stays exactly as it was. Choose one in Deep SPIKE → Visual; the choice, the switch and the intensity are remembered.
- **Words as they are sung.** Inside Press the song opens with its cover information, then words appear one by one as they are sung. Timed lyrics come from [LRCLIB](https://lrclib.net); the current song's title, artist, album and length are sent there, only for music players and only while Press is open. Nothing is saved to disk. This is on by default; switch **Add lyrics** off under Press and nothing is sent. [Data and permissions](PRIVACY.md).
- **The camera opens only by a click.** After Mirror closes, the next hover shows Now Playing instead of turning the camera on.
- **Recordings are not cut.** Switching Spaces or displays no longer closes SPIKE while it records. If the camera disconnects, the clip is saved and the preview returns when the camera does.
- **Every click counts.** Quick repeated next and previous clicks all reach Spotify and Music.
- **Clear reasons, one click to fix.** If SPIKE cannot read or control the player, Now Playing says why and the message opens the right place. The media helper restarts by itself after a failure.
- **Readable tinted glass.** Text, controls and visuals turn light or dark to match the tint. Clear glass is now plain glass: only Depth adds a veil, so text over a busy window can be harder to read at Depth 0.
- **Remembers more.** The chosen display and the no-notch mode survive a relaunch.
- **Lighter with the player open.** On the owner's M3 Pro, development builds went from about 40–55% of one core to 21–38%. The release build was not measured separately.

### Known limits in preview.8

- Lyrics depend on LRCLIB: some tracks have no timed words there. Word positions inside a line are estimated from the line's timing, and Spotify's tempo-matched mixes can put them slightly beside the voice.
- The camera changes passed offscreen checks but have not been tried with a real camera being unplugged.

## Changed in preview.7 · fit and finish

- **Settings always fit.** With Solid and Transparent background, the opacity slider now sits in the Transparent row, so Deep SPIKE no longer slides over the player or squeezes More… and Done against the edge. With Liquid Glass, Tint shares the colour row and Depth takes the row below, so nothing is cut off.
- **Long GIFs work.** GIFs with more than 240 frames are thinned evenly at the same speed instead of being refused. Files up to 40 MB are accepted (was 16 MB).
- **A tidy installer.** The DMG opens as a small window with SPIKE beside Applications and the SPIKE icon on the disk.

## Changed in preview.6 · clear and simple

- **Liquid Glass settings.** With Liquid Glass selected, Appearance shows its own controls: **Clear glass** (frosted or clear), **Tint** in the SPIKE colour and **Depth**, a window-coloured veil that keeps text readable on busy wallpapers. The chosen glass now stays exactly as set in Now Playing, Mirror and settings, and through collapse and expand; before, it fell back to frosted whenever settings closed. Reset returns the standard glass. Settings persist between launches.
- **One gesture for settings.** Right-click, two-finger tap or Control-click opens Deep SPIKE directly; doing it again closes it. The long context menu is gone: everything it held is in the settings pages or under **More…**, including Quit.
- **A timeline for every source.** Browsers and other players now show the progress bar too, read-only; Spotify and Apple Music stay seekable.
- **Smoother Deep SPIKE.** Closing settings no longer makes the surface blink, the settings pages have no scroll surface, and clear glass keeps a light veil and text halo so it stays readable over white windows.
- **English interface.** Every label, hint, status message and macOS permission prompt is now in English.

## Changed in preview.5 · solid surface

- Clicks no longer fall through empty parts of the expanded panel to the window or desktop underneath. The panel background now absorbs the pointer behind all controls, for every surface material. This fixes the known issue of preview.4.

## Changed in preview.4 · hardware optimization

- The expanded Now Playing visual analyses audio with Accelerate (vDSP) instead of per-sample Swift loops. Frequency bins are laid out once per audio device, not on every frame.
- Spotify and Apple Music are read incrementally: each second checks only play state and track ID. Title, artist, album and progress are re-read on a track or state change, or every 10 seconds. Automation permission is checked every 30 seconds instead of every second.
- The list of running apps is cached and refreshed on app launch or quit.
- Transport feels quicker: play/pause re-reads the player right after the command, the icon swaps with a system symbol transition, and commands no longer wait behind a polling tick.
- The timeline grabs anywhere on its row (bar and time labels), glides between updates, grows on hover and never ignores a new drag while an earlier seek is still answering.
- On the owner's M3 Pro, with the player expanded and Spotify playing, SPIKE dropped from about 52–55% CPU (development build) to about 28% (release build). Most of what remains is the live visual and interface animation. The decorative logo effects (Pulse, Orbit, Breathe, VHS) still redraw at 30 fps; set the effect strength to 0 if you want the lowest background load.

### Known issue in preview.4 (fixed in preview.5)

With the experimental **Liquid Glass** material, parts of the expanded panel can let the pointer through to the app or desktop underneath, so a click meant for SPIKE may land on another window. Until this is fixed, switch the surface material in Deep SPIKE → Appearance if this happens to you.

## Changed in preview.3

- Tighter spacing around the expanded panel, with the same artwork size.
- A Now Playing timeline with elapsed time and duration for sources that provide both. Click or drag to seek in Spotify and Apple Music when the running player has macOS Automation access.
- Artwork decoding runs off the UI thread. SPIKE retains the current Spotify cover across transient metadata gaps during play and pause.

[Preview 2 with the Pulse icon](https://github.com/kirilldodon2-ux/SPIKE/releases/tag/v0.1.0-preview.2).

## Included

- Compact hover surface with Now Playing and Mirror.
- Music-priority source selection, local controls and an audio-reactive ASCII visual.
- Click-to-photo and hold-to-video with explicit microphone use and local files.
- Deep SPIKE appearance, system colours, transparency, Rainbow, Liquid Glass with tint and depth, personal image and effects.
- Bounded audio cleanup retries and an audio quit deadline independent of video finalisation.

## Checked and remaining

Owner UX on M3 Pro, deterministic self-checks, synthetic JPEG/MOV, audio fault scenarios, real Metal, source/candidate notices and ad-hoc signatures have been checked. The owner reported successful launch and reopening from Applications after the macOS app-specific exception; the exact profile/package context is still being clarified. The full browser installation checklist, macOS grants/update behaviour and broad hardware/OS compatibility remain open. Video saving was confirmed by the owner; live sound and recovery scenarios are not fully established.

Preview 3 uses SDK 26.5 and Xcode 27’s icon compiler. The release candidate passed the complete self-test and signature checks. The mounted DMG was checked against that candidate. The owner verified the Spotify cover fix in the development app. Live seeking and Apple Music timeline behavior still need hardware verification. The DMG checksum is available in the release assets.

The binary is arm64. Metadata minOS14 is a build floor, not a complete support matrix. System audio needs14.2+, native Glass26+. There is no Developer ID/notarization, automatic updater or launch-at-login function. The app-specific macOS exception is system-controlled; a previous generic Finder launch failure on another Mac remains undiagnosed.

The system-media helper is experimental and uses undocumented behaviour. Apple Music favourite saving is present but live-library verification remains open. Persistent audio HAL failure can retain resources until termination; a quit deadline is not proof of every kernel operation succeeding. Mirror recovery, fullscreen/Spaces/multiple displays and some keyboard/accessibility interactions need further hardware checks.

Mirror light remains disabled. Artwork-colour themes and additional features are not part of this preview.

[Install](INSTALL.md) · [Build](BUILD.md) · [Permissions](PRIVACY.md) · [Notices](../THIRD_PARTY_NOTICES.md)
