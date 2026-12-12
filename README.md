# FFmpeg Context Menu for Windows

**Right-click. Pick a format. Done.**

FFmpeg can do almost anything with video, audio and pictures - it just insists
that you ask in fluent command line. This project puts it into the Explorer
context menu, so you can ask with a right-click instead.

| | What you get |
|---|---|
| 🎬 **Video** | Convert to **MP4** (H.264 / H.265) · **MKV** · **WebM** · **MOV** · **GIF**<br>Compress by quality, to **4K · 1440p · 1080p · 720p · 480p**, or to a target size like *25 MB*<br>Trim · rotate · remove audio · thumbnail · merge |
| 🎵 **Audio** | Convert or extract to **MP3** · **M4A** · **Opus** · **OGG** · **WMA** · **FLAC** · **ALAC** · **WAV** · **AIFF** |
| 🖼️ **Pictures** | **JPG · PNG · WebP · HEIC · AVIF · TIFF · BMP** to JPG, PNG or WebP<br>Scale (3840 … 640 px or custom) · rotate |
| 📁 **Folders & drives** | All of the above for every file inside, in one go |

Results land next to the original (`holiday.mov` → `holiday_720p.mp4`), and
nothing is ever overwritten. Available in English and German.

## Why?

- **No converter app.** No opening it, dragging files in, digging through
  settings tabs and closing the "Upgrade to Pro!" pop-up. You are already
  looking at the file - just right-click it.
- **No command line.** No googling "ffmpeg resize video 720p", no copy-pasting
  commands from an AI, no batch loop for sixteen files. Select all sixteen,
  right-click ▸ 720p.
- **No mystery binaries.** The only comparable tool I found ships prebuilt
  executables that got 16 detections on VirusTotal. This one is plain, readable
  PowerShell; the tiny launcher is compiled on your PC from
  [its source](src/launcher/Launcher.cs), and FFmpeg comes SHA256-verified from
  the [BtbN builds](https://github.com/BtbN/FFmpeg-Builds).

## Installation

1. Download the [latest release](https://github.com/TBrownity/ffmpeg-context-menu/releases/latest)
   ("Source code (zip)") and extract it.
2. Double-click **`install.cmd`**.

No admin rights, no account, no newsletter. FFmpeg is downloaded automatically
unless it is already in PATH.

**Windows 11:** the menu is under **"Show more options"** (or
Shift+right-click).

To remove it, run `uninstall.cmd` or use Windows Settings ▸ "Installed apps".
Everything goes, FFmpeg included.

## Usage

- **Files:** select one or many ▸ right-click ▸ **FFmpeg** ▸ … - all of them
  run in one window with progress.
- **Folders:** right-click a folder, a drive or the empty area of an open
  folder (files directly inside, no subfolders).
- **Merge:** select files ▸ right-click ▸ Send to ▸ **FFmpeg - Merge**.
- **Settings:** FFmpeg ▸ **Settings…** - quality, audio bitrate, output folder,
  language.

<details>
<summary><b>Details on the options</b></summary>

- "Convert" does not offer the format a file already has; files already in the
  target format are skipped.
- The window closes by itself when everything succeeded and stays open on
  errors, warnings or skipped files.
- **Custom resolution…** - `900` makes the shorter side 900 px, `1600x900`
  fits the video inside that box. Videos are never scaled up.
- **Custom size…** (pictures) - `1000` makes the longer side 1000 px,
  `1600x900` fits the picture inside that box. Pictures may be scaled up
  (Lanczos).
- **Target file size or bitrate…** - a size in MB (e.g. `25` for an upload
  limit) or a video bitrate in kbit/s. Encodes in two passes, so it takes
  about twice as long; a size too small for the video's length is refused.
- **Trim…** - start and end as `90`, `1:30` or `0:01:30.5`. "Precise"
  re-encodes, "Fast" copies but can only cut at keyframes.
- **Merge** sorts by file name. Matching files are joined losslessly, others
  are matched to the first file and re-encoded.
- **Pictures:** "Scale" and "Rotate" keep the format; HEIC and AVIF become JPG.
  Phone photos are turned upright by their EXIF orientation, but EXIF data
  (date, location) is not carried over. Transparency becomes white in JPG.

</details>

<details>
<summary><b>What the presets do</b></summary>

| Menu entry | FFmpeg settings |
|---|---|
| .mp4 (H.264) / .mov | libx264 CRF 20 (settings: 18 / 20 / 23), AAC 192 kbit/s |
| .mp4 (H.265) | libx265 CRF 26 (settings: 23 / 26 / 28), tagged `hvc1` for Apple devices, AAC 192 kbit/s; file named `_hevc.mp4` |
| MKV | all tracks copied, no re-encoding |
| WebM | VP9 CRF 32, Opus 128 kbit/s |
| GIF | 12 fps, at most 480 px wide, own color palette |
| .mp3 / .m4a / .opus / .ogg / .wma | LAME VBR q2 / AAC 192 kbit/s / Opus 128 kbit/s / Vorbis q5 / WMA 192 kbit/s; AAC, Opus and Vorbis tracks are copied |
| FLAC / ALAC / WAV / AIFF | lossless: FLAC / Apple Lossless in `.m4a` / PCM 16-bit / PCM 16-bit big-endian |
| High / medium / low quality | H.264 CRF 23 / 28 / 32, AAC 160 / 128 / 96 kbit/s |
| 2160p … 480p | shorter side scaled down to that size, never up; H.264 CRF 23 |
| Target file size or bitrate | H.264 two-pass; AAC 128 kbit/s; file named `_25MB` / `_2500kbps` |
| Rotate | H.264 CRF 18 |
| Remove audio | video copied unchanged |
| Thumbnail | frame at 10 % of the length |
| Pictures: .jpg / .png / .webp | JPEG q2 (settings: q1 / q2 / q5) / PNG / WebP quality 90 (settings: 97 / 90 / 75) |

All of this lives in `Get-FFmpegArguments` in
[`src/FFmpegContextMenu.psm1`](src/FFmpegContextMenu.psm1).

</details>

<details>
<summary><b>Settings file</b></summary>

The settings window stores everything in
`%LOCALAPPDATA%\FFmpegContextMenu\settings.json`, which can also be edited by
hand. It can also be opened via Windows Settings ▸ "Installed apps" ▸ FFmpeg
Context Menu ▸ **Modify**.

| Setting | Values | Meaning |
|---|---|---|
| `OutputFolder` | `next`, `subfolder` | results next to the original or in a subfolder `FFmpeg` |
| `VideoQuality` | `high`, `standard`, `small` | .mp4 and .mov conversions |
| `ImageQuality` | `high`, `standard`, `small` | .jpg and .webp pictures |
| `AudioBitrate` | `128`, `192`, `256`, `320` | .mp3, .m4a (AAC) and .wma |
| `KeepWindowOpen` | `true`, `false` | keep the window open after success, too |

The language is stored in `language.txt`. Invalid values fall back to the
default.

</details>

<details>
<summary><b>Installer options</b></summary>

```
install.cmd -Language en          menu language: en, de or auto (default: Windows display language)
install.cmd -UpdateFFmpeg         download FFmpeg even if it is installed or in PATH
install.cmd -SkipFFmpegDownload   download nothing, use ffmpeg from PATH
```

Everything is installed per user to `%LOCALAPPDATA%\FFmpegContextMenu`.

</details>

<details>
<summary><b>Troubleshooting</b></summary>

- **The menu is missing when many files are selected:** right-click the folder
  instead.
- **Nothing happens:** company PCs can block PowerShell scripts through Group
  Policy.
- **(Un)installing waits for running programs:** close open FFmpeg windows and
  try again.
- **An antivirus flags `FFmpegContextMenu.exe`:** the launcher is compiled
  locally and not signed. Its source is
  [`src/launcher/Launcher.cs`](src/launcher/Launcher.cs) - about as exciting as
  a queue and a mutex can be.
- **Windows 11 top-level menu:** needs a native shell extension, see
  [PLAN.md](PLAN.md), "Later".

</details>

<details>
<summary><b>For developers</b></summary>

```
src/Install.ps1, Uninstall.ps1  per-user installation
src/launcher/Launcher.cs        collects Explorer's calls into one window
src/Start-FFmpegJob.ps1         job script running in the visible window
src/Show-Settings.ps1           settings window (FFmpeg ▸ Settings…)
src/FFmpegContextMenu.psm1      actions, FFmpeg arguments, menu and registry layout
src/i18n/en.psd1, de.psd1       texts per language
tests/                          Pester tests
```

Explorer starts one process per selected file. The launcher queues each call;
whoever gets the action's mutex waits until nothing new has arrived for 1.2
seconds and then opens a single window for all files.

```powershell
.\src\Start-FFmpegJob.ps1 -Action scale-720 -Path a.mov, b.mov
.\src\Start-FFmpegJob.ps1 -Action compress-target -Path a.mov -Options @{ Mode = 'Size'; Value = 25 }
```

**Tests** need PowerShell 7 and [Pester 5](https://pester.dev), the integration
tests also ffmpeg in PATH: `Invoke-Pester ./tests`

**New language:** copy `src/i18n/en.psd1` to `<code>.psd1`, translate it, add
the code to `$script:Languages` in the module, save as UTF-8 with BOM and run
the tests.

</details>

## License

[MIT](LICENSE). FFmpeg is not part of this repository; the downloaded builds
are licensed under the GPL. The FFmpeg logo is not part of it either: the
installer fetches the official icon from ffmpeg.org for the menu entry. FFmpeg
is a trademark of Fabrice Bellard; this project is not affiliated with the
FFmpeg project.
