<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/spike-icon-dark.png">
    <img src="docs/assets/spike-icon-light.png" width="104" height="104" alt="SPIKE Pulse app icon">
  </picture>
  <h1>SPIKE</h1>
  <p><strong>A little space on either side.</strong></p>
  <p>Music on the left. Mirror on the right.</p>
  <p>
    <a href="https://github.com/kirilldodon2-ux/SPIKE/releases/tag/v0.1.0-preview.8">Download the preview</a> ·
    <a href="docs/INSTALL.md">First launch</a> ·
    <a href="docs/MANIFESTO.ru.md">Манифест · RU</a>
  </p>
  <p><sub>Native macOS · Apple Silicon · Open-source preview</sub></p>
</div>



<p align="center"><a href="https://github.com/kirilldodon2-ux/SPIKE/releases/download/v0.1.0-preview.8/SPIKE-press-play-film.mp4"><img src="docs/assets/spike-press-play.webp" width="100%" alt="SPIKE opens at the notch, plays two songs as drawn letters, takes a selfie and tucks back in"></a></p>

<p align="center"><sub>PRESS PLAY · <a href="https://github.com/kirilldodon2-ux/SPIKE/releases/download/v0.1.0-preview.8/SPIKE-press-play-film.mp4">the film with sound (MP4, 22 MB)</a><br>“Spike” drawn by Kristi · Music in the film: Cocteau Twins, “Heaven or Las Vegas” · Oklou, “blade bird”</sub></p>

<div align="center">

**New · [preview.8 «press play»](https://github.com/kirilldodon2-ux/SPIKE/releases/tag/v0.1.0-preview.8)** — every track gets its own look<br>
Five new visuals · words as they are sung · colours from the cover · the camera opens only by a click

</div>

<table>
  <tr>
    <td width="33%" valign="top"><strong>Lives at the notch</strong><br>Hover to open, move away to tuck it back. No dock icon, no window to manage.</td>
    <td width="33%" valign="top"><strong>Music you can look at</strong><br>Artwork, controls, a live timeline and six visuals that move with your Mac’s sound.</td>
    <td width="33%" valign="top"><strong>A mirror in one click</strong><br>Click for a selfie, hold for video with sound. Files land on your Mac, nowhere else.</td>
  </tr>
  <tr>
    <td valign="top"><strong>Real Liquid Glass</strong><br>Clear or frosted, tinted in your colour, with depth you dial in. It stays exactly as you set it.</td>
    <td valign="top"><strong>One gesture away</strong><br>Right-click or two-finger tap opens Deep SPIKE right under the live surface. Again to close.</td>
    <td valign="top"><strong>Light on the Mac</strong><br>Native Swift, AppKit, SwiftUI and Metal, vDSP audio analysis. About half the CPU of earlier builds with the player open.</td>
  </tr>
</table>

## Small, on purpose

Not every useful moment needs a whole window.

Some things are needed for a few seconds: see what is playing, linger on an album cover, glance at yourself, catch a photo or a short video. Then carry on.

SPIKE gives those moments a small place around the Mac's notch. It stays close to what you are already doing, opens when you hover, and tucks away when you leave.

The music side is a pleasant place to look while listening, thinking or taking a little pause. The mirror side is a place to look into. Your own image or GIF makes that place yours.

Two everyday things, carefully made. That is the shape of SPIKE.

<p align="center"><strong>A player to look at. A mirror to look into.</strong></p>

## Music, within reach

See the current track, artwork and playback controls without leaving your work. Click the artwork or track details to return to the source app.

Every source that reports its position now gets a timeline with elapsed time and duration. With macOS Automation access, you can seek in Spotify and Apple Music right from it; browsers and other players show it read-only.

Playing music gets priority over browser media and incidental playback. The visual beside it moves with the Mac's output audio and takes its colours from the artwork. When the audio is quiet, the visual is quiet too.

![Now Playing on frosted glass: artwork, track and artist, controls, a timeline with elapsed time and duration, and the ASCII visual](docs/assets/spike-now-playing-timeline.png)

## Six ways to see a song

Pick one in **Deep SPIKE → Visual**. The letters are the track's own title, artist and album; the colours come from its cover; the movement comes from the sound.

![Flow, Press, Fall, Collage, Sand and Drops reacting to three different tracks](docs/assets/spike-visuals.gif)

- **Press** — the title set like a wood-type poster, every letter changing its weight and width with the music.
- **Fall** — the same letters, loose, thrown up by the beat and left to land.
- **Collage** — a cut-up record sleeve that rearranges itself.
- **Sand** — grains on a vibrating plate. Low and high notes draw different figures.
- **Drops** — liquid that splits and joins.
- **Flow** — the original ASCII current, unchanged.

| Press | Sand |
| :---: | :---: |
| ![Press setting the words of a long title on light Liquid Glass](docs/assets/spike-press-light.png) | ![Sand drawing its figure inside the cover's rounded frame](docs/assets/spike-sand.png) |

### Words, as they are sung

Choose Press and let the song play. It opens with its title, artist and album, then each word steps into the poster when it is sung. No timed words for a track? Press simply stays Press.

![Press on White Flag, with the word being sung as the largest row](docs/assets/spike-press-lyrics.png)

This is the one thing in SPIKE that uses the network. While Press is open, the title, artist, album and length of the current song go to [LRCLIB](https://lrclib.net), a community lyrics database. Switch **Add lyrics** off under Press and nothing is sent. Coverage and timing depend on what people have added there.

## A quick look at yourself

Open Mirror for a camera preview. Click for a photo. Hold to start a video with microphone sound, then click to stop.

Photos and videos are saved on your Mac, to Desktop or a folder you choose. The camera opens when you choose Mirror; the microphone is added only for a recording you start.

![Mirror in its recording view, with red corner brackets](docs/assets/spike-mirror.png)

## Liquid Glass, your way

On macOS 26 and later SPIKE can wear Apple’s native Liquid Glass. Pick **Clear glass** for the see-through look or keep it frosted, add a **Tint** in the SPIKE colour, and set **Depth**, a soft veil that keeps text readable over busy or white windows. The glass holds its look everywhere: Now Playing, Mirror, settings, collapsed or open.

![SPIKE Now Playing on native Liquid Glass](docs/assets/spike-glass.png)

Tint it dark and the text, the controls and the letters of the visual turn light with it.

![Dark tinted Liquid Glass with its settings open below the player](docs/assets/spike-glass-dark.png)

## Make the little space yours

Choose a colour, use the macOS palette, soften the background with transparency, or try Rainbow and Liquid Glass with its own tint, depth and clarity. Text and controls follow the surface; artwork, camera pixels and your personal image keep their own colours.

Put a PNG, JPEG or GIF on the right. Add a little Pulse, Orbit, Breathe or VHS if you like. The same object can feel different while keeping its two familiar actions.

| Pink | Purple | Orange | Sand |
| :---: | :---: | :---: | :---: |
| ![Collapsed SPIKE in pink](docs/assets/spike-colour-pink.png) | ![Collapsed SPIKE in purple](docs/assets/spike-colour-purple.png) | ![Collapsed SPIKE in orange](docs/assets/spike-colour-orange.png) | ![Collapsed SPIKE in sand](docs/assets/spike-colour-sand.png) |

Right-click, two-finger tap or Control-click SPIKE to open Deep SPIKE below the live surface. Change a setting and see the result above it. Folders, display, music permissions, experiments and Quit live under **More…**.

<details>
<summary>Deep SPIKE — the design study</summary>

![Design study showing SPIKE extending down into its appearance settings](docs/assets/spike-deep-design.png)

This is the design mockup that guided the settings layout. The screenshots above show the running app; this study is not a screenshot of the current controls.

</details>

<details>
<summary>At rest, on the desktop</summary>

![Collapsed SPIKE beside the notch area on the owner's desktop](docs/assets/spike-at-rest.png)

The artwork and personal image stay nearby. Hover to open; move away to return to the compact surface.

</details>

## Try SPIKE

Open the [preview release](https://github.com/kirilldodon2-ux/SPIKE/releases/tag/v0.1.0-preview.8) and download **SPIKE-0.1.0-preview.8-arm64.dmg** under Assets.

1. Open the DMG and drag **SPIKE.app** to **Applications**.
2. Launch SPIKE from Applications.
3. If macOS asks, follow its app-specific **Open Anyway** flow.

This preview is ad-hoc signed, without Developer ID/notarization. You do not need Xcode or a terminal to install it. The source-code ZIP/TAR files are for developers. [First launch and the new-profile check](docs/INSTALL.md).

<details>
<summary>Compatibility and preview limits</summary>

| Item | Current status |
| --- | --- |
| Binary | Apple Silicon / arm64; Intel is not verified |
| Hardware | Main UX tested by the owner on a MacBook Pro M3 Pro |
| Minimum OS | Build metadata says macOS 14; this is not a tested support matrix |
| System audio visual | macOS 14.2+ and its system permission |
| Native Liquid Glass | macOS 26+; ordinary material fallback on unsupported/accessibility configurations |
| Downloaded first installation | Still awaiting the new-profile test; another Mac is also unverified |
| Updates / launch at login | Manual update; launch at login is not implemented |

Spotify and Music can be read through local Automation. Other system metadata uses a disableable experimental helper that relies on undocumented MediaRemote behaviour and may stop working after a macOS update. The visual analyses the Mac's combined output audio, which can include more than the selected track. Source-app permissions and platform failures can affect individual features.

The current screenshots show owner use and appearance choices. They are not a claim of broad hardware compatibility. [Full preview notes](docs/RELEASE_NOTES.md).

</details>

## Local by design

No SPIKE account, telemetry or cloud upload. Camera use is explicit, recordings stay local, and audio samples are analysed in memory without PCM files. The only network request is the **Add lyrics** lookup: it runs only while Press is open, can be switched off, and never covers browser pages. macOS manages the permissions for each feature.

Some diagnostic errors can include media metadata. [Data and permissions](docs/PRIVACY.md).

## Built close to the Mac

Swift + AppKit + SwiftUI, with Metal for the visual. One native surface, with platform services behind it. No external Swift Package dependencies; the small media helper is vendored with its notice.

[Build from source](docs/BUILD.md) · [Development history](docs/HISTORY.md) · [Third-party notices](THIRD_PARTY_NOTICES.md)

SPIKE grew out of ONE / ONE NOOK as its own small experiment. Historical ONE names remain in paths and the bundle identifier.

Own code and project documentation use the [MIT licence](LICENSE). Third-party terms remain in force. Media artwork shown in the screenshots belongs to its respective creators; see the [image notes](docs/assets/README.md). Branding/assets review remains separate before public publication.

<p align="center"><strong>SPIKE / dodon.one</strong><br><sub>Music beside your work. A mirror for a moment.</sub></p>
