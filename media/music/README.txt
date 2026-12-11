Songs every GG script can play (gg_lib music zones: a jukebox, a shop's radio). Drop MP3 files here.

- Add a line for each song to library.json:
    { "id": "warehouse-groove", "file": "warehouse-groove.mp3", "title": "Warehouse Groove",
      "artist": "Someone", "length": 183, "cover": "warehouse-groove.jpg" }
  id: unique, never changes (scripts and queues use it). length: the song's length in seconds; the
  server moves to the next song when it has passed, so keep it right. cover is optional: an image in
  this folder (.jpg, .png or .webp).
- Every file here is downloaded by each player when they join, so keep songs small (128 kbps MP3)
  and only ship what the server plays.
- Only music you may share: your own, CC0 / public domain, or a licence that allows redistributing
  the file. Credit the artist in CREDITS.md.
- After adding files: refresh, then restart gg_lib.

Scripts play them through gg.music (modules/music) or gg_lib's music exports.
