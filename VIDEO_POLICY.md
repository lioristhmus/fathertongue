# Video dubbing and translation notes

[日本語](VIDEO_POLICY.ja.md) · [Get started](README.md) · [Privacy](PRIVACY.md) · [Model terms](MODEL_LICENSES.md)

## Listen to captions on YouTube or X

1. Connect the extension to the Mac app. Bring the video into view, turn on captions in the player and press play. The largest visible playing video takes priority.
2. To keep a bilingual record, select **Save this session’s viewing history, subtitles and translations on this Mac** before starting. Choose each time you watch. To change this setting, stop dubbing and choose again.
3. Click **Start dubbing**. The Mac translates each displayed caption and speaks it. Choose languages, voice and original volume under **Caption dubbing** on your Mac.
4. The video continues at the speed you chose. Seeking clears speech from the previous position. When the extension detects a YouTube ad, it restores the original mix and resumes dubbing when the same video and captions return. For a different video, choose **Start dubbing** again.

**Translate from audio.** For videos with captions baked into the picture or without a caption track, open **Audio Translation** on your Mac. Pause other tabs playing sound and select your browser and languages. Use caption dubbing for timestamped notes.

**Read the page.** Choose **Translate this page** to translate visible YouTube titles, descriptions and comments or the text of X posts. Set up automatic translation for selected sites in the extension.

## Play your own video and subtitles

Choose **Open video and subtitles…** in the extension. Select a browser-playable video and its subtitles. Confirm your rights to use and translate both files. To save notes, enter an optional title and turn on saving before you start dubbing.

- Use a video up to 24 hours long and a UTF-8 SRT or WebVTT file up to 4 MiB, 30,000 cues and 700 UTF-16 code units per cue.
- The player reads text and timing, merges simultaneous starts and ends an overlapping cue at the next start.
- To revisit your notes, choose the same pair of files and turn on saving again.

## Revisit a passage

Open the video in **Watch history** to see the original, translation or both. Star a line to find it in bookmarks. During a matching session with saving enabled, jump to that line. An external link opens a timestamped YouTube page or the X post.

Each line that overlaps a watched interval is saved as a whole. If a session ends while translation is pending, the original may appear on its own. When you opt in again, the app reuses matching translations based on video, timing, source text, languages and translation settings. It uses the current voice and translates new or changed segments as you go.

## What stays on your Mac

- On YouTube, the extension reads visible player captions and the playback clock. On YouTube or X, it can also read a showing track’s [active cues](https://developer.mozilla.org/en-US/docs/Web/API/TextTrack/activeCues). The local connection carries the service, a random session ID, playback time, speed, duration, state, saving preference and at most one current caption per update. With saving on, it also carries a YouTube ID and available title, or an X post ID and video index.
- Local video plays in the browser. The app receives playback information and up to 20 timed cues per update looking ahead up to 45 seconds. When saving, the app also receives your optional title and a fingerprint based on video size, duration, up to 64 KiB at each end of the video and the full subtitle file.
- Notes live in `~/Library/Application Support/fathertongue/Video Notes/notes.sqlite`. Records include the identifier, title, duration, watched intervals, position, update time, language and model information, captions, translations and bookmarks. YouTube timing can vary by 450 ms at either end, or 800 ms when both cues are four seconds long with the same text of at least 12 characters. X and local files use exact times.
- In **Watch history**, delete a video or all records to remove notes and bookmarks. Deleting the active note also stops saving for that session. Under **Usage statistics**, pause or reset daily viewing time and use **Audio cache** to clear speech from older versions. Manage exported copies and backups where you saved them.

## Choose your material

Use your own recordings or material you may translate and save. Follow the applicable [YouTube terms](https://www.youtube.com/static?template=terms) or [X terms](https://x.com/en/tos) for automated access to displayed captions. Before keeping or sharing notes, check the rights holder’s conditions and the copyright rules where you live. [Manage your own subtitles in YouTube Studio](https://support.google.com/youtube/answer/2734705?hl=en).
