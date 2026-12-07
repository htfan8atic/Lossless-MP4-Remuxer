# Lossless MP4 Remuxer

**Version 3.2 — Windows GUI**

A Windows PowerShell/Windows Forms utility for remuxing an existing MP4 with **user-selected audio tracks (including TrueHD/ATMOS) and complete chapters from an MKV**, without re-encoding the MP4 video. Designed especially for Dolby Vision 3D (MV-HEVC / Profile 20) sources, but the file picker also accepts other MP4 movies.

> **Note:** Version 3.2 has been tested on Windows with representative source files, but compatibility is not guaranteed for every MP4/MKV combination or playback device. Keep your original source files and verify the finished output before relying on it.

## Features

- GUI file picker for original MP4 and source MKV
- GUI file picker for `ffmpeg.exe`, `MP4Box.exe` and `mkvmerge.exe`; FFprobe is required alongside FFmpeg
- Select **any number of MKV audio tracks** to import (TrueHD/ATMOS preselected when detected, but optional)
- Select which **original MP4 audio and subtitle tracks** to retain; no forced-subtitle auto-retention
- Import chapters from the MKV and label new chapters sequentially
- Recognize **47.952 FPS MP4 + 23.976 FPS MKV** as a 2× relationship; skip timestamp stretching and perform automatic audio offset analysis
- Recognize **48.000 FPS MP4 + 24.000 FPS MKV** as a 2× relationship; skip timestamp stretching and perform automatic audio offset analysis
- Recognize **48.000 FPS MP4 + 23.976 FPS MKV** as a 24.000/23.976 timing mismatch; apply the existing MKV audio/chapter timestamp adjustment and perform audio sync analysis
- Detect 23.976 / 24.000 video frame-rate differences and use MKVToolNix to stretch selected MKV audio **container timestamps** and chapters to MP4 timing
- Optional waveform-based audio offset analysis; a confidently detected offset is applied to all selected MKV audio tracks
- No video or selected-audio re-encoding; unsupported codecs are rejected rather than transcoded
- Background analysis/remux processes, activity log, cancellation, elapsed time and approximate ETA
- Working files are automatically removed following a successful remux and retained if processing fails/cancels

**Timing caveat:** MKVToolNix timestamp stretching adjusts container timestamps but does not change the underlying **TrueHD/ATMOS** audio samples or guarantee a playback-speed correction. Verify audio synchronization at the beginning, middle, and end of the remuxed movie, particularly with 48.000 FPS MP4 and 23.976 FPS MKV combinations.

## Screenshot

![Lossless MP4 Remuxer GUI](app-screenshot-v3.1.png)

## Requirements

- Windows 10 or Windows 11, Windows PowerShell 5.1, .NET Windows Forms
- [FFmpeg + FFprobe](https://www.gyan.dev/ffmpeg/builds/)
- [GPAC / MP4Box](https://github.com/gpac/gpac/releases)
- [MKVToolNix / mkvmerge](https://mkvtoolnix.download/downloads.html#windows)

You do not need to install these in fixed folders: use the GUI's **Browse** buttons to point to the executables, wherever they are installed.

## Download and run

1. Open [Releases](https://github.com/htfan8atic/Lossless-MP4-Remuxer/releases) and download **`Lossless_MP4_Remuxer_3.2.zip`** from the v3.2 assets.
2. Extract *all* files into the same folder (for example `C:\Tools\LosslessMP4Remuxer\`).
3. Double-click **`Lossless MP4 Remuxer 3.2.vbs`** for a GUI with no terminal, or use the `.bat` launcher.
4. Browse to your dependencies if needed. Select the MP4 and MKV and click **Analyze sources**.
5. Select the desired original MP4 tracks and MKV audio tracks, review the plan, and start remuxing.
6. Inspect the output's selected audio tracks, chapters, and Dolby Vision/3D playback before deleting or moving anything.

For further details, see `README - START HERE.txt` and `REVIEW_AND_KNOWN_LIMITATIONS.md`.

## Files

| File | Function |
|---|---|
| `Lossless MP4 Remuxer 3.2.vbs` | No-console launcher |
| `Lossless MP4 Remuxer 3.2.bat` | Alternate launcher |
| `Lossless MP4 Remuxer 3.2 GUI.ps1` | Windows Forms GUI |
| `Lossless MP4 Remuxer 3.2 Engine.ps1` | Remux workflow |
| `Source Analysis Worker.ps1` | Source inspection |
| `Remuxer Sync Analysis.ps1` | Experimental sync comparison |
| `app-icon.png` / `app-icon.ico` | GUI / window artwork |

## License and third-party software

This repository uses the MIT License (see `LICENSE` in the repository). FFmpeg, GPAC/MP4Box, and MKVToolNix are separate projects with their own licenses and are **not bundled** with this ZIP.
