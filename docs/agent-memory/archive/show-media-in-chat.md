---
name: show-media-in-chat
description: Show figures and videos in the chat as they are produced (stills inline, videos in the browser pane)
metadata:
  type: feedback
---

User, 2026-10-01: "show pictures and videos as they come in the chat".

**Why:** the user wants to watch docs/simulation output as it is made, not only read reports.

**How to apply:** collect media in `PottsEcosystem/chat-media/` (outside every repo; never commit). Show PNGs inline with Read. For an mp4, make a frame strip (`ffmpeg -i x.mp4 -vf "select=not(mod(n\,20)),scale=240:-1,tile=6x1" -frames:v 1 x_strip.png`) and Read it, and add the video to `chat-media/index.html`, served by the `chat-media` launch config (`PottsEcosystem/.claude/launch.json`, port 8765) in the browser pane. Agents producing media copy it there and message the coordinator. Related: [[docs-paper-fidelity]].

2026-10-19: user had to ask again ("show images in chat") after I only linked videos in the gallery. With every video, also extract a still (ffmpeg -sseof) and send it in chat (SendUserFile, display render) in the same reply.
