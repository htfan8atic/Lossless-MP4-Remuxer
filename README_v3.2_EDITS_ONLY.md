# GitHub v3.2: safe update instructions

This package intentionally DOES NOT contain README.md, CHANGELOG.md,
LICENSE, or any screenshot or artwork. Your existing GitHub edits stay intact.

Verified current main README (December 7, 2026):
- Heading: # Lossless MP4 Remuxer
- Version: 3.1
- Custom screenshot section is between Features and Requirements:
    ## Screenshot
    ![Lossless MP4 Remuxer 3.1 GUI](app-screenshot-v3.1.png)
- The screenshot file `app-screenshot-v3.1.png` exists in the repository.
- Existing README also has custom guidance and a Files table.

STEP A — UPLOAD THE PROGRAM FILES
Upload only the files in this ZIP to main (commit message:
'Update remuxer source for v3.2'). Existing files can remain in the repository.
Do not delete the older v3.1 scripts unless you intentionally want to.

STEP B — EDIT README.md ON GITHUB (do not replace the whole file)

1. Near the top, change:
   **Version 3.1 — Windows GUI**
   to:
   **Version 3.2 — Windows GUI**

2. Under Features, ADD the following bullet immediately after
   the existing 47.952 FPS bullet:
   - Recognize 48.000 FPS MP4 paired with 24.000 FPS MKV as an exact 2× match (no stretching), or with 23.976 FPS MKV as a 24.000/23.976 timing mismatch using the existing container-timestamp adjustment; this is not a guaranteed TrueHD speed conversion.

3. Update the existing Timing caveat to:
   **Timing caveat:** MKVToolNix timestamp stretching changes container/packet timestamps, not encoded TrueHD samples or playback speed. Verify TrueHD/Atmos synchronization at the beginning, middle and end of the movie, particularly with 48.000 FPS MP4 + 23.976 FPS MKV pairs.

4. KEEP YOUR SCREENSHOT SECTION EXACTLY AS IS:
   ## Screenshot

   ![Lossless MP4 Remuxer 3.1 GUI](app-screenshot-v3.1.png)

   The screenshot still depicts v3.1. You can keep that label, or change
   only the alt text to 'Lossless MP4 Remuxer GUI'. DO NOT change the image filename.

5. In Download and run, replace:
   Lossless_MP4_Remuxer_3.1.zip  -> Lossless_MP4_Remuxer_3.2.zip
   Lossless MP4 Remuxer 3.1.vbs -> Lossless MP4 Remuxer 3.2.vbs
   In the Files table, change launcher entries to 3.2, and use:
   Lossless MP4 Remuxer 3.2 GUI.ps1
   Lossless MP4 Remuxer 3.2 Engine.ps1

6. Keep the rest of your README content and your screenshot/image in place.

STEP C — UPDATE CHANGELOG.md
Immediately below '# Changelog', insert the contents of
CHANGELOG_ENTRY_v3.2.md. Keep all v3.1, v3.0 and v2.0 history.

STEP D — RELEASE
After committing the source and docs to main, draft a new release:
- Tag: v3.2 (create from updated main)
- Title: Lossless MP4 Remuxer v3.2
- Description: paste RELEASE_NOTES_v3.2.md
- Attach the separate user-download ZIP:
  Lossless_MP4_Remuxer_3.2.zip
- Do NOT attach this SAFE_UPDATE zip as the application asset.
- Leave v3.0 and v3.1 releases/tags untouched.

Note: TrueHD speed correction is still not guaranteed by timestamp stretching.
