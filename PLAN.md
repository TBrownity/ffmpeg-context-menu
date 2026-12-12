# Plan: FFmpeg context menu for Windows Explorer

The decisions this project is built on. Everything listed here is implemented;
open points are at the end.

## Decisions

| Topic | Decision |
|---|---|
| Platform | Windows Explorer, Windows 10 and 11 (on 11 under "Show more options") |
| Approach | PowerShell scripts + registry entries. The scripts accept any number of files, so a future native Windows 11 extension (`IExplorerCommand`) can call them unchanged |
| Options | Presets run immediately; only "Trim…", "Custom resolution…", "Target file size or bitrate…" and "Custom size…" (pictures) open a dialog |
| Installation | Current user only: registry under `HKCU`, files under `%LOCALAPPDATA%\FFmpegContextMenu`, no admin rights |
| FFmpeg | Downloaded by the installer (BtbN builds from GitHub, `win64-gpl`, latest release, SHA256-verified) |
| Output | Next to the original (`holiday_720p.mp4`), never overwrite, `_1`, `_2` … on conflicts |
| Folders | "FFmpeg ▸" also on a folder icon, a drive and the empty area of a folder; files directly in the folder only, no subfolders |
| File types | Menu registered per extension (`SystemFileAssociations\.mp4` …), not via the PerceivedType "video"/"audio": many extensions lack it out of the box, and developer tools often turn `.ts` into text |
| Many files | Our entries use `MultiSelectModel = Player` (no limit of 15); all calls of one action are collected into **one** window |
| Merge | Via "Send to ▸ FFmpeg – Merge" (receives all files in one call) |
| Icons | Every menu entry has one, drawn at install time as `.ico` (16–64 px) from the Windows symbol font (Segoe Fluent Icons, Segoe MDL2 Assets on Windows 10) in one blue that reads on light and dark menus; no image files in the repository. The "FFmpeg" entry gets the official logo instead: it has no published license, so the installer fetches `https://ffmpeg.org/favicon.ico` (checked to be a valid .ico) rather than the repository shipping it, and saves it as `ffmpeg-logo.ico`: Explorer caches icons by path, so a new path avoids a stale film strip; after registering, `SHChangeNotify(SHCNE_ASSOCCHANGED)` makes Explorer drop its cached icons. Offline the drawn film strip stays. The launcher carries this icon, so "Send to" and "Installed apps" show it too. Without the font the menu simply has no icons |
| Dialogs | Sharp on scaled screens (DPI aware at the system DPI, layout scaled from 96 dpi) and dark when Windows apps use dark mode (dark title bar via DWM, controls colored and partly painted by a small C# helper compiled at run time); high contrast keeps the system colors. If compiling fails, the dialogs still work, just light and blurry. Error message boxes stay light |
| Language | English by default, German translation; follows the Windows display language, `-Language` overrides it |
| License | MIT; FFmpeg is downloaded, not distributed |

## Menu

For video files:

- **Convert ▸** MP4 (H.264) · MP4 (H.265) · MKV (no re-encoding) · WebM (VP9) · MOV (H.264) · GIF
- **Extract audio ▸** MP3 · M4A · Opus · OGG (Vorbis) · WMA · FLAC · ALAC · WAV · AIFF
  (AAC, Opus and Vorbis are copied when the track already has that codec);
  audio formats are only here, not under "Convert"
- **Compress ▸** high / medium / low quality · Target file size or bitrate… · 2160p (4K) · 1440p (WQHD) · 1080p · 720p · 480p · Custom resolution…
- **More ▸** Trim… · rotate 90° clockwise / counterclockwise · Remove audio · Thumbnail (JPG)

For audio files: **Convert ▸** the same audio formats

For pictures (`.jpg .jpeg .png .webp .heic .heif .avif .tif .tiff .bmp`):

- **Convert ▸** JPG · PNG · WebP
- **Scale ▸** longest side 3840 / 2560 / 1920 / 1280 / 640 px · Custom size…
- **Rotate ▸** 90° clockwise / counterclockwise

For folders and drives: as for video files, but without "Trim…" (start and end
differ per video), plus **Convert images ▸** and **Scale images ▸** (no
rotation: it rarely applies to every picture). Audio actions process video and
audio files, picture actions pictures only, all others video files only.

"Convert" never offers the format of the file itself: extensions that are a
conversion target (`.mp4 .mkv .webm .mp3 .m4a .flac .wav .jpg .jpeg .png
.webp`) get their own menu tree without that entry (`Menus\Image-jpg` for
`.jpg` and `.jpeg`); all other extensions share `Menus\Video`, `Audio` or
`Image`.

## Behavior

- The file list is fixed at the start; newly created files are not processed
  again in the same run.
- "Convert" and "Extract audio" skip files already in the target format
  (`.jpeg` counts as JPG).
- Pictures: "Scale" and "Rotate" keep the format; HEIC/HEIF/AVIF, which
  FFmpeg cannot write, become JPG. Tiled HEIC photos (iPhone) are read through
  their stream group (`[0:g:0]`), so ffprobe is asked for stream groups for
  these formats only (older ffprobe does not know the option). Transparency is
  put on white for JPG. GIF stays out: mostly animated, so picture actions
  would keep only the first frame.
- "Custom resolution…" asks once per run: `900` = shorter side, `1600x900` =
  fit inside without distortion, plus quality. Never scales up.
- "Custom size…" (pictures) asks once per run: `1000` = longer side,
  `1600x900` = fit inside without distortion (16 to 16383 pixels, the WebP
  limit; odd sizes allowed). Picture sizes scale up as well as down
  (Lanczos), unlike videos: a picture is often enlarged on purpose.
- "Target file size or bitrate…" asks once per run for a size in MB or a
  video bitrate in kbit/s and encodes H.264 in two passes. The size mode
  computes the bitrate per file from its length (4 % reserve for the
  container), lowers the audio bitrate for tight budgets, refuses sizes that
  leave less than 50 kbit/s of video, and repeats the second pass with a lower
  bitrate (up to three times) if the result is still too large. If even that
  fails, the file is kept, a warning is shown and the window stays open.
- One window shows "[3/16]" and FFmpeg's progress, then a summary. It closes
  at once when every file succeeded and stays open on failures, warnings or
  skipped files until a key is pressed (keys pressed during the run are
  discarded first). Cancelling a dialog closes it, too. Half-written outputs
  are deleted on errors.
- Settings: a window ("FFmpeg ▸ Settings…" at the end of every FFmpeg menu,
  below a separator, and "Installed apps ▸ Modify") stores them in
  `settings.json` in the installation folder, which can also be edited by
  hand. The installer writes the defaults only if the file is missing; missing,
  wrongly typed or unknown values fall back to the defaults, whose encoder
  settings are those of the presets table in the README. Keys: KeepWindowOpen,
  OutputFolder (next / subfolder "FFmpeg"), VideoQuality and ImageQuality
  (high / standard / small), AudioBitrate (128–320). The language stays in
  `language.txt`; changing it in the window rewrites the menu entries and
  "Send to". The launcher starts the window without a console
  (`-Settings`), a mutex keeps it to one window, and the menu entry uses
  `MultiSelectModel = Single` so a selection does not start it once per file.
- Format entries show the extension first and the format in brackets
  (".mp3 (MP3)", ".m4a (AAC)").
- Installing and uninstalling wait up to 20 seconds for running launchers or
  ffmpeg.exe and otherwise stop with a visible message before changing anything.

## Architecture

```
Explorer ──► FFmpegContextMenu.exe  (tiny launcher, no window)
               │  queues the call and collects via a mutex
               ▼
             powershell.exe Start-FFmpegJob.ps1  (one visible window per collection;
               │                                  -Settings: Show-Settings.ps1, no console)
               │  uses FFmpegContextMenu.psm1 (actions, arguments, file names, texts)
               ▼
             ffmpeg.exe / ffprobe.exe  (%LOCALAPPDATA%\FFmpegContextMenu\bin)
```

The launcher is compiled at install time with the `csc.exe` of the .NET
Framework that every Windows 10/11 has. It is needed because Explorer would
otherwise flash a console window for every selected file.

## To test on Windows (cannot be checked in CI)

1. Does the menu stay visible with more than 15 selected files
   (`MultiSelectModel = Player` in submenus)? If not: use the folder menu or
   "Send to"; as a follow-up, an installer switch that raises
   `MultipleInvokePromptMinimum` system-wide.
2. Is "Trim…" hidden when several files are selected
   (`MultiSelectModel = Single`)?
3. Do 16 selected files really end up in one window?
4. Download and checksum of the FFmpeg builds.
5. Dialogs on a second monitor with a different scaling: they are drawn at
   the system DPI (checked at 300 %), so Windows stretches them there.
6. Target size with a long real video (e.g. 10 minutes to 25 MB): how close to
   the target does it land without a retry?

## Later

- Native Windows 11 extension (`IExplorerCommand` + sparse MSIX) that calls
  `Start-FFmpegJob.ps1` with all files directly.
