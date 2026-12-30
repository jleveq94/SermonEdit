# SermonEdit

A simple Mac app for finishing recorded sermons: fix the picture, make the voice sound professional, trim the ends, cut out sections, add titles, and export for YouTube and podcasts.

It is built for an **Apple Silicon Mac (M1 or newer) on macOS 14 Sonoma or later**, using Apple's own video and audio engines. The only outside code is the open-source LAME MP3 encoder, which is included and built automatically.

## What it does

**Picture**
- Light: Exposure, Brightness (midtones), Contrast, Highlights, Shadows, Black level, plus an **Auto Light** button
- **White balance in one click:** press *Pick Skin Tone* and click the speaker's face (or *Pick White* and click a white shirt or wall). The correction is done in linear light like a camera's white balance, and puts skin on the broadcast "skin tone line" so it looks true to life
- **Color Match wizard** for consistent skin tones every week: choose a profile → pick a frame → click the face → fine-tune with scopes → save. The first week creates a profile (the speaker's exact skin hue, saturation and face brightness, plus your look); every week after, the new recording is matched to it automatically
- **Scopes:** vectorscope with the skin-tone line and a brightness waveform, measured from the graded picture exactly as it will export (toggle with the scope button next to Compare)
- Color: Temperature, Tint, Saturation, Vibrance
- Color wheels for Shadows, Midtones and Highlights
- Noise reduction and sharpening
- Optional `.cube` LUTs (ready-made looks)
- Hold **Compare** (or press **C**) to see the original

**Audio (built in, no plugins needed)**
- Channel fix for when the soundboard feed is only on the left or right side
- Rumble filter (low cut), **Noise Reduction** (finds and turns down steady background noise like HVAC, hiss and hum by itself) and **De-Reverb** (turns down lingering room echo), plus Apple's **AI Voice Isolation** for music or crowd noise, and a noise gate
- Tone controls (Warmth, Mud cut, Presence, Air) with presets
- Leveler, so quiet and loud parts of the sermon even out
- **Limiter** at the very end of the chain (after plugins): Output Gain and a true-peak Ceiling (−1 dBTP), with a live **loudness guide** that shows the level against the YouTube (−14 LUFS) or podcast (−16 LUFS) target, says how much to raise or lower the gain, and can set it for you
- On export, the level is checked again and fine-tuned to the target you choose, or kept exactly as set in the Limiter

**Waves and other plugins**
- Add any installed Audio Unit plugin (Waves, FabFilter, iZotope and others). They run after the built-in tools.
- Opens each plugin's own window. Settings are saved with the project and used for export.

**Editing**
- Set the start and end points, and cut out any number of sections (with tiny automatic crossfades, so cuts don't click)
- Lower-third and centered titles that fade in and out
- Zoomable timeline with thumbnails

**Outro bumper**
- Drop a logo (a PNG with a transparent background, or a JPG) on the timeline and it's added as an outro after the sermon's End point: the logo on Black, White, Chapel Green or Parchment, fading in from black and out to black, with an optional **slow zoom in or out**.
- Set the length, zoom amount, logo size, background and fades in the **Outro** tab. It plays in the preview after the End point, and scrubbing past the end of the recording shows it.
- Every logo you add is kept in **Saved Outros**. Each week, drag one onto the timeline (or click **Add**), or star one to add it to every new sermon automatically.
- It's part of the video export only; the audio-only podcast file doesn't include it.

**Export**
- **Resolution:** same as the recording, or scaled down to 1440p, 1080p, 720p or 540p (a sharp Lanczos filter, and never scaled up). Titles scale with it.
- **Small file quality** for YouTube and the web: about 3.4 Mbps for 1080p at 30 fps (about 1.6 GB an hour, a third of High). YouTube re-compresses every upload, so it looks the same there and uploads much faster. 50/60 fps recordings can be halved to 25/30 fps.
- **Live progress:** while it exports, the Export window shows the frame being rendered, overall progress, each step (audio, loudness, video, MP3) with a tick when done, the time elapsed and left, and the render speed. The Dock icon shows the percentage, so you can work in other apps.
- **Use Smallest Good-Quality Settings** sets all of that in one click: HEVC, 1080p, Small file, 30 fps at most. New projects start with it; projects saved before keep their own settings.
- **YouTube / Web:** HEVC 10-bit `.mp4` (recommended)
- **Most compatible:** H.264 `.mp4`
- **Archive master:** ProRes 422 HQ `.mov`
- **Audio only:** MP3 for podcasts (mono 128 kbps recommended for speech, about 58 MB per hour), M4A, or WAV

**Projects:** each sermon is a project file (`.sermonedit`, kept in Documents ▸ SermonEdit Projects unless you choose elsewhere). Use **New Project from Video** (⌘N), **Open Project** (⌘O) or **Open Recent** to move between recordings at any time. Once saved, a project saves itself as you work; double-click one in Finder to open it. The project stores your edits and where the recording is, not a copy of the video.

**Before/after:** every Picture and Audio section has an on/off switch in its header. Off keeps the settings but skips them, in the preview and the export, so you can hear or see the difference instantly.

**Updates:** SermonEdit checks GitHub once a day for a newer release. **SermonEdit ▸ Settings…** (⌘,) or **Check for Updates…** shows your version and the latest one, with a **Download Update** button that downloads the new DMG straight from the release. You can turn off the automatic check there.

**Looks:** Save a **Look** (picture and sound, including plugin settings) and choose **Use for all new sermons**, and every new recording starts already corrected.

## Why brightening won't make it pixelated

Brightened video usually looks blocky for three reasons. Each one is handled here:

1. **8-bit math.** Every adjustment is calculated in 16-bit floating point, in linear light, on the GPU. Tone and color changes are combined into one high-precision 3D table instead of being stacked as several 8-bit steps.
2. **8-bit output.** Exports are 10-bit HEVC with 1,024 shades per channel instead of 256, so dark gradients don't band.
3. **Too little bitrate.** Bitrates are set generously for the resolution and frame rate. The resolution is never scaled down.

The biggest factor is still the recording itself (see **Things to check** below).

## Install and run

You need Apple's free developer tools. In Terminal, run:

```bash
xcode-select --install
```

Then download this project and build the app:

```bash
git clone https://github.com/jleveq94/SermonEdit.git
```

```bash
cd SermonEdit && ./scripts/build-app.sh --install
```

This creates `SermonEdit.app` and copies it to your Applications folder. To build without installing, leave off `--install` and open `build/SermonEdit.app`.

Alternatively, if you have Xcode installed, open `Package.swift` in Xcode and press ▶︎ Run.

### Making a DMG for a release

```bash
./scripts/make-dmg.sh
```

This builds the app and creates `build/SermonEdit-<version>.dmg`, named after the version in `Resources/Info.plist` (`CFBundleShortVersionString`).

Next to the app, the DMG holds a **Read Me** for users (`Distribution/Read Me.txt`), the **Companion Buttons**, the **Logos** and the **Licenses**.

**Every release is built the same way.** Each change is built and tested once on a Mac, on its work branch, before it's merged; main isn't built again. To release, bump `CFBundleShortVersionString` in `Resources/Info.plist` (for example to `1.1.0`), merge to main, and publish a release with the tag `v1.1.0`. GitHub Actions then:

1. Finds the DMG from the tested build of that exact commit, checks its version matches the tag, and attaches it to the release. This runs on Linux, so it doesn't wait for a Mac and takes a minute or two.
2. Adds the standard install and update instructions (`Distribution/release-notes-footer.md`) to the release notes, unless they already have an `## Install` section.

If there's no matching tested DMG (for example the version in `Info.plist` wasn't bumped), it builds, tests and attaches one on a Mac instead, with the version taken from the tag.

The DMG holds the app, the Read Me (`Distribution/Read Me.txt`), the Companion Buttons, the Logos and the Licenses; the build stops if any of them is missing. It's where **Check for Updates** in the app finds new versions. To redo a release's DMG, open **Actions → Build → Run workflow** and enter its tag.

The app is signed ad-hoc (no Apple Developer ID), so on another Mac the first launch needs a right-click on SermonEdit → **Open** → **Open**.

### Using Waves plugins

1. In **Waves Central**, make sure your plugins are installed with the **AU** (Audio Unit) format and that they are licensed on this Mac.
2. In SermonEdit, go to **Audio → Plugins → Add Plugin…**, search for "Waves", and pick the **Stereo** version of a plugin (for example "C1 comp Stereo").
3. Click **Edit** to open the plugin's own window.

Good Waves choices for sermons, in this order: **NS1** (noise) → **Renaissance DeEsser** → **CLA Vocals** or **R-Vox** → **L2** isn't needed, because SermonEdit's final limiter already does that job.

## Weekly workflow

1. Open the ProPresenter recording (or drag it onto the window).
2. Press **Space** to play. Press **I** where the sermon starts and **O** where it ends.
3. To remove a section, press **X** at its start and **X** again at its end.
4. In **Picture**, click **Auto Light**, then fine-tune. In **Audio**, choose a tone preset.
5. In **Titles**, add a lower third with the sermon title and speaker.
6. Click **Export**, choose **YouTube / Web**, and tick **Also export an audio file** to get an MP3 for the podcast at the same time.

After the first week, save your settings as a Look and click **Use for all new sermons**. From then on, step 4 is usually already done.

### Keyboard shortcuts

| Key | Action |
| --- | --- |
| Space | Play / pause |
| ← / → | Step one frame (Shift: one second) |
| J / K / L | Back 5 s / pause / forward 5 s |
| I / O | Set start / end at the playhead |
| X | Mark the start, then the end, of a section to cut |
| C | Compare with the original |
| ⌘N / ⌘O | New project from video / open project |
| ⌘S / ⇧⌘S | Save / save as |

## Things to check

These have a bigger effect on quality than any editing:

- **ProPresenter recording settings.** Record at the highest quality available: ProRes 422, or H.264/HEVC at a high bitrate of 30 Mbps or more for 1080p. A low recording bitrate is the main cause of blocky dark areas, and no editor can fully undo it.
- **Expose the camera correctly in the room.** Brightening by more than about +1 stop always shows some noise. Use the noise reduction slider when you need to lift a lot.
- **Use a soundboard mix made for the stream.** The house mix is set for the room, so the voice often sounds thin on a recording. A separate aux or matrix send for the recording helps a lot.
- **Check which channel the board is on.** If the voice is only in one ear, use **Audio → Sound source** to fix it.
- **Keep the original recordings** until the edited version is uploaded. SermonEdit never changes the original file.
- **Music copyright.** If worship songs are in the recording, cut them, or make sure your CCLI Streaming License covers them, so YouTube doesn't block the video.
- **Captions.** YouTube creates automatic captions for free. Clearer audio from this app makes them more accurate.

## Project layout

```
Sources/SermonEdit/
  Core/     Models, cut/trim math, color math, .cube LUT reader, loudness meter (EBU R128)
  Video/    GPU frame renderer (Core Image, 16-bit float) and custom 10-bit compositor
  Audio/    Built-in effects, real-time preview engine, Audio Unit (Waves) hosting, offline renderer
  Export/   Two-pass audio (process + limit → measure loudness → fine-tune), AVAssetWriter video export, MP3 encoder
  ../CLame/ LAME MP3 encoder (C source, built with the app)
  UI/       SwiftUI interface
Tests/      Unit tests for the math (run with `swift test`)
```

## Look and brand

The logo and colours come from the "SermonEdit Logo Design" Figma file:

- **Emblem:** a gold steeple and cross whose door is a playhead. It's drawn in code (`UI/Brand.swift`) with the same paths as the Figma file. SVG and PNG versions are in `Branding/`.
- **Colours:** Chapel Green #203F37, Warm Gold #E8BD78, Parchment #F7F3E9 and Editor Ink #141E1B. The editor uses dark green panels with warm cream text and gold highlights.
- **Neutral picture surround:** the area right around the video stays neutral grey on purpose, because a coloured surround changes how skin tones look.
- **Type:** Cormorant Garamond SemiBold for the wordmark and headings ("Sermon" upright, "*Edit*" in italic). Everything else uses the Mac system font.
- **Bitfocus Companion buttons:** 72 × 72 button images (Play, In, Out, Mark, Cut, Export) in the brand colours are in `Branding/companion/`. In Companion, edit a button and choose the PNG as its image; set the button's actions in Companion as usual.
- **Regenerating the icon:** `node scripts/make-icon.js` (needs Playwright) writes `Resources/AppIcon.png` and everything in `Branding/`, then `python3 scripts/make-icns.py` (needs Pillow) makes `Resources/AppIcon.icns`.

The fonts are bundled in `Resources/Fonts` under the SIL Open Font License (license files included).

MP3 encoding uses [LAME](https://lame.sourceforge.io) 3.100 (encoder only), included in `Sources/CLame` under the LGPL license (see `Sources/CLame/COPYING.LGPL`).

Project files are saved in `~/Library/Application Support/SermonEdit`, and decoded audio is cached in `~/Library/Caches/SermonEdit`. You can delete the cache at any time.
