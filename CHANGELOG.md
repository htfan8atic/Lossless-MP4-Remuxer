# Changelog

## v3.1 — 47.952 FPS, FFprobe JSON correction, GUI polish

- Accept 47.952 FPS MV-HEVC MP4 paired with 23.976 FPS MKV, without timestamp stretch; sample sync and apply a confidently detected common offset across selected MKV audio tracks.
- Separate FFprobe stdout JSON from diagnostic output to avoid Invalid JSON primitive errors.
- Make Start remux prominent with dark charcoal fill and white bold text; bold Cancel operation.
- Add About window with app title, By ht2tweak, icon, version and Close button.
- Shorten main title and rename second source choice to Blu-ray/UHD MKV (audio + chapters).
- Media remux and playback must be tested on Windows/hardware before release is considered validated.

## v3.0 — Windows GUI with multi-MKV audio selection

- Added GUI checklist to choose multiple MKV audio tracks; TrueHD/Atmos defaults to selected if present.
- Applies the same MKV timestamp stretch and confidently detected synchronization offset to each selected MKV audio track.
- Preserves selectable original MP4 audio/subtitle tracks and embedded MKV chapters.
- GUI includes dependency browsing, activity log, cancel, elapsed time, estimated time remaining, and custom app artwork.
- Renamed the preceding multi-audio candidate to v3.0 across launchers, GUI, engine, and instructions.
- **No new media-processing algorithm was introduced in this repackaging.**

## v2.0 — CLI

- Initial public Windows command-line remuxing workflow.
