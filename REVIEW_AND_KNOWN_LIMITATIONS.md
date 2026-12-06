# Lossless MP4 Remuxer 3.0 — code review and limitations

Reviewed against the 2.3.3 ZIP baseline. This is a source-level audit, **not** a Windows execution or end-to-end media validation.

## Changes in 3.0

- Replaced the engine's use of PowerShell's reserved `$input` variable with `$sourceMP4`.
- Replaced the GUI's use of `$args` automatic variable with a dedicated `$launchArgs` variable.
- Omitted empty original-track retention options to avoid mis-parsed PowerShell 5.1 arguments.
- Disabled file-picker Browse controls while background work is running.
- Retained asynchronous source analysis and remux progress monitoring, cancellation, output preview and optional audio sync estimation.
- Prevented stale track selections from being used when source paths change.
- Enlarged UI and activity-log space; moved title icon to upper left and gave logging buttons more room.
- Added preflight free-space estimation before staging gigabyte-sized temp files.
- Fixed BAT/VBS launchers to ASCII for Windows Script Host compatibility.
- Bundled the approved Lossless MP4 Remuxer logo artwork on a transparent background as `app-icon.png` and a Windows title-bar `app-icon.ico` derived from it. The larger logo appears beside the source selection controls.
- Added dedicated README and this audit report.

## Outstanding testing and media limitations

1. **Not yet Windows-tested.** A complete smoke test is required on PowerShell 5.1/Windows 10 or 11, including non-ASCII paths, long paths, and display scaling at 100%, 125% and 150%.
2. **Timing is packet/container-only.** MKVToolNix timestamp stretching does not resample or change the native playback speed of compressed TrueHD. Synchronization after MKV→MP4 conversion must be checked in the real target player.
3. **TrueHD in MP4 is nonstandard.** Dolby Atmos bitstream, 3D MV-HEVC dual-view and Dolby Vision behavior depend on playback software and exact file structures.
4. **Automatic sync is advisory.** It estimates a constant offset by decoding samples at multiple positions. Differences between theatrical/Blu-ray/streaming mixes or alternate cuts can make results inaccurate or inconclusive. Final verification remains necessary.
5. **MP4Box warning compatibility.** Unknown-box diagnostics for `vexu`/`mebx` do not by themselves guarantee preservation of those structures. Confirm dual-eye playback and metadata after every GPAC remux.
6. **Size and throughput.** GPAC chapter updates and track removals may rewrite 20+ GiB MP4s multiple times. Optimizing to one pass would require compatibility validation before changing the pipeline.
7. **Frame-rate recognition.** The 24/23.976 classification uses FFprobe average/nominal stream fields; unusual files can be rejected conservatively.
8. **Estimated free space** is intentionally conservative and can be inaccurate with sparse/compressed files, and may fail on unusual network volume configurations.
9. **Cancel behavior** terminates the descendant process tree on Windows; partially written working files are retained for diagnosis.
10. **Track list** depends on MP4Box's `-info` output format and FFprobe track identifiers; unsupported subtitle formats may not be selectable or retained.
11. **Manual/CI testing** recommended before publishing to GitHub: add PowerShell parser checks, process mocks, integration tests with ordinary MP4/MKV and representative DV MV-HEVC samples, and chapter/audio stream-count assertions.

## Suggested future engineering cleanup

- Split the 700+ line processing engine into tested modules for external processes, metadata/chapter parsing, validation, audio sync, and MP4 container operations.
- Replace ad-hoc log polling with an explicit structured events file (JSON Lines) and track real per-stage byte progress.
- Add regression tests for Unicode filenames, empty optional parameters, multiple TrueHD tracks, large subtitle counts and forced flags.
- For subsequent branding changes, replace both app-icon.png and app-icon.ico using the same approved source artwork.

This version is a **test candidate**. Do not publish it as a verified stable release until Windows and media playback tests pass.

## Version 3.0 change
- MKV audio selection supports multiple tracks, one default TrueHD if available.
- MKV frame-rate stretch and estimated offset apply to every selected track.
- Codec-level stream-copy validation and output track-count checks added.
- Source track mapping relies on audio-track order being consistent between mkvmerge and FFprobe; aborts on count mismatches.
- Nonstandard MP4 codecs and timestamp retiming remain player-dependent; final verification is essential.
- Not Windows-runtime or movie-tested.
