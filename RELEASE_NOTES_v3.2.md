# Lossless MP4 Remuxer v3.2

## Changes since v3.1

- Added detection of 48.000 FPS MV-HEVC MP4 files when paired with 23.976 FPS audio-source MKVs.
- Maps the 48.000 / 23.976 combination to the existing 24.000 / 23.976 MKVToolNix timestamp-adjustment path.
- Treats 48.000 / 24.000 and 47.952 / 23.976 as exact doubled frame-rate matches without stretching.
- Retains the v3.1 GUI refinements, About box, FFprobe JSON fix, and sync analysis.

## Important limitation

The MKVToolNix adjustment changes timestamps, not the encoded TrueHD/Atmos sample timing. Accurate synchronization after this operation is not guaranteed. Verify results with real media at the beginning, middle and end before publishing or relying on this build.

## Requirements

Windows PowerShell 5.1, FFmpeg/FFprobe, MKVToolNix, and GPAC MP4Box.
