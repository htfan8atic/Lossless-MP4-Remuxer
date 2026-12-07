## v3.2 — 48.000 FPS MV-HEVC support

- Recognize 48.000 FPS MP4 paired with 23.976 FPS MKV and route to the existing 24.000/23.976 container-timestamp adjustment.
- Recognize 48.000/24.000 and 47.952/23.976 MP4/MKV pairs as exact doubled-rate matches without timestamp stretching.
- Keep the GUI's existing automatic audio sync analysis and delay handling.
- Preserve Dolby Vision/MV-HEVC video and existing GUI improvements.
- **Limit:** Timestamp adjustment is not encoded TrueHD/Atmos speed conversion; verify output lip-sync throughout the movie.

