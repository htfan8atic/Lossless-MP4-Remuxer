LOSSLESS MP4 REMUXER 2.0 - WINDOWS SETUP
==========================================

REQUIRED APPS (install before launching; locations can vary):
  FFmpeg (including FFprobe): https://www.gyan.dev/ffmpeg/builds/
    Suggested extraction: C:\ffmpeg\bin\ffmpeg.exe and ffprobe.exe
  GPAC / MP4Box: https://github.com/gpac/gpac/releases
    Suggested installation: C:\Program Files\GPAC\MP4Box.exe
  MKVToolNix: https://mkvtoolnix.download/downloads.html#windows
    Suggested installation: C:\Program Files\MKVToolNix\mkvmerge.exe

Extract BOTH files from this ZIP into any writable folder, e.g.
  C:\Tools\LosslessMP4Remuxer\
Double-click Lossless MP4 Remuxer 2.0.bat.

The script attempts to locate tools via PATH, standard locations, user
installation folders, and installed-application registry paths. It tests that
the found program launches. If a dependency is missing, it displays its
name and download URL, then the message:
  Please download and install the missing apps, then re-try Lossless MP4 Remuxer
It exits without prompting for media files.

HOW IT WORKS
  1. Pick original MP4 (original is never edited or overwritten).
  2. Pick MKV containing both TrueHD Atmos audio and chapters.
  3. Check source frame rates. If they match, no timing adjustment is made.
     For 23.976 MKV + 24.000 MP4, stretch MKV audio/chapter packet timestamps
     by 1000/1001. For 24.000 MKV + 23.976 MP4, stretch by 1001/1000.
     Original MP4 video frame rate remains unchanged.
  4. Review the complete plan. Confirm ONLY ONCE with Y to begin.
  5. When needed, MKVToolNix makes a temporary MKV with adjusted timestamp
     information. TrueHD is copied directly from that MKV to temporary MP4;
     MP4Box then imports it alongside the original video's working copy.
  6. Remove original lossy audio, keep identifiable English forced subtitles,
     replace chapters from the selected MKV, verify output tracks & chapters.
  7. Save the output next to the original MP4 and remove temporary work files
     after success. On failure, keep temporary files for inspection.

There is no additional audio-delay question or processing.
No separate chapters XML file is required.

Output (remuxed) MP4 should play fine in Zidoo, Dune, and Amlogic-based
media players, and on mini-PC hardware running LibreELEC.

IMPORTANT
  Timestamp stretching changes container packet timing, not encoded audio
  sample data or Dolby Atmos metadata. Playback rate and sync behavior may
  depend on the player. FFmpeg and MP4Box do not officially guarantee TrueHD
  support in MP4 for every player. Keep your original files and test lip sync
  at the beginning, middle and end as well as Dolby Vision, 3D, and Atmos.
  Some MP4Box operations rewrite large files and may require ample disk space.
  This script has not been tested end-to-end on your own hardware and files.
