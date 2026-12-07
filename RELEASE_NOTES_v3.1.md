# Lossless MP4 Remuxer v3.1

Windows GUI release adding support for 47.952 FPS MP4 / 23.976 FPS MKV pairings, FFprobe JSON output handling, and a refined GUI.

### Highlights
- 47.952/23.976 2× relationship: no audio/chapter timestamp stretching; use sampled audio sync analysis and apply a reliable common delay to selected MKV audio tracks.
- FFprobe and MKVToolNix JSON parsing fix separates command diagnostics from stdout.
- Dark charcoal **Start remux** action with legible white text; bold **Cancel operation** label.
- **About** window: app title, `By ht2tweak`, existing icon, Version 3.1, Close.
- Window title no longer includes `- GUI`; source selector reads `Blu-ray/UHD MKV (audio + chapters)`.

### Requirements
Windows 10/11 and Windows PowerShell 5.1, plus externally installed FFmpeg/FFprobe, GPAC/MP4Box, and MKVToolNix.

### Install
Extract `Lossless_MP4_Remuxer_3.1.zip` fully into one directory and run `Lossless MP4 Remuxer 3.1.vbs`. Existing executable paths may be remembered. Test on a sample first.

### Caveats
An end-to-end Windows remux and device playback were not tested in this build environment. Auto sync can be inconclusive for differing mixes or cuts; do not assume an undetected offset is zero. The container and selected audio codecs may not work on every player. Timestamp stretching does not retime encoded TrueHD samples.
