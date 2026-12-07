LOSSLESS MP4 REMUXER 3.1 - WINDOWS GUI
==================================

Start: Double-click "Lossless MP4 Remuxer 3.1.vbs" (no terminal window).
Alternative: double-click the .bat launcher. Do not run as administrator unless necessary.

REQUIREMENTS (provide executable paths in the GUI):
* FFmpeg + FFprobe: https://www.gyan.dev/ffmpeg/builds/
* GPAC / MP4Box: https://github.com/gpac/gpac/releases
* MKVToolNix: https://mkvtoolnix.download/downloads.html#windows
* Windows 10/11 with Windows PowerShell 5.1 and .NET Framework / Windows Forms.

Choose an MP4 and an MKV containing video, audio and chapters.
Analyze sources, choose the original MP4 audio/subtitle tracks to retain,
then choose any number of MKV audio tracks to import. TrueHD is preselected
when available, but can be deselected. Review the plan and start remuxing.

The MP4 video and 3D metadata tracks are stream-copied, not encoded.
An MKV with a different frame rate may receive MKVToolNix timestamp
stretching on ALL SELECTED MKV audio tracks and chapter timing. This DOES NOT change encoded TrueHD
sample timing; hardware/player audio synchronization must be verified.
Atmos audio in MP4 is nonstandard and compatibility cannot be guaranteed.

Auto-sync is a sampled decoded waveform comparison against original MP4
audio. It may be inconclusive with different mixes or alternate movie cuts.
The remux is NOT a substitute for manual sync verification.

KEEPING TRACKS
The original MP4 audio and subtitle checklists are opt-in.
Nothing, including forced subtitles, is retained automatically.
Selected MKV audio tracks are independently chosen. An estimated offset is
applied identically to each selected MKV track after frame-rate stretching.
The sync check uses one primary selected MKV track, preferably TrueHD.
Supported stream-copy audio codecs are TrueHD, AC-3, E-AC-3, AAC, MP3, DTS
and ALAC. Unsupported tracks are rejected before modifying the working MP4;
there is no fallback transcoding. MP4Box/player codec compatibility varies.

FILES AND SAFETY
The source files are never deliberately overwritten. The new MP4 is put
beside the original and ends in .Lossless.Remuxed.mp4. Working folders
.lossless_mp4_work_* are beside the input MP4. They're deleted after a
successful remux and retained for troubleshooting after failure/cancel.
Sync reports may also be saved beside the input movie.
The GUI activity log has Copy log and Open log controls.

ICON
The app-icon.png and app-icon.ico assets are bundled with the launcher.
Replace the PNG if you wish to customize the in-window artwork.

RELEASE QUALITY
Static review and ZIP checks can be performed without Windows; actual
Windows Forms launch, 3D/Dolby Vision preservation, TrueHD bitstream
playback, timing stretch, track selection and sync verification must be
validated against representative input files before public release.

BRANDING (v3.1)
The approved logo appears in the Windows title bar and to the right of the source selection controls. Keep app-icon.png and app-icon.ico alongside the scripts.

New in 3.1: 47.952 FPS MP4 / 23.976 FPS MKV uses no audio/chapter stretch. Five-point automatic sync check estimates a consistent audio delay and applies it to all selected MKV audio tracks. See CHANGES_v3.1.txt.

GUI UPDATES (v3.1 current build)
- Dark charcoal, bold white Start remux button when enabled.
- Bold Cancel operation label.
- About button with title, By ht2tweak, bundled app artwork, Version 3.1 and Close.
- Main window title simplified; Blu-ray/UHD MKV source label updated.
