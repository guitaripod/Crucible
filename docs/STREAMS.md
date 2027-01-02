# Streams from Jellyfin and Emby

What the two servers really hand out when a film is not played as it lies on the disk, measured on Jellyfin 12.4.0 and Emby 4.10.3 with films that carry their own clock in the picture. Plex needs none of this. `JellyfinWords` and `EmbyWords` ask, `CutPlaylist` and `PieceMender` put the lists right, `SubtitledPlaylist` the subtitles.

## Jellyfin

- It lists pieces of an even length whatever the film is cut like. A picture it passes on as it is can only be cut at a key picture, so after a jump the player shows another second than it says. Of a file whose key pictures can be read (`KeyPictures`), the list is written again with the real lengths (`PieceFault.even`).
- Of a Matroska file it drifts further with every jump. Asked for with `segmentLength=1` it gives one piece for each key picture, and the header has to be asked for with the same length (`PieceFault.drifting`).
- A passed-on stream that begins in the middle has no sound for its first half second. A download that goes on asks for the piece before it once and throws it away.
- A subtitle it has yet to read out of a large file takes minutes, and the player shows no picture meanwhile. Text that is not there after 1.5 seconds is left out of that piece, and the next one has it.

## Emby

- Its MP4 pieces count from zero each time it starts over, and it starts over whenever a piece is asked for before it is made. Apple's player then loses the picture. MPEG-TS pieces say their own time, ten seconds ahead, and the server waits with them.
- Where it passes the picture on, the first piece after a jump begins at the key picture before its place, seconds early. Encoded pieces are exactly where they belong.
- So on Apple devices a film opens in Crucible itself (`OriginalFiles`), for everybody, and where that cannot be, it is encoded into MPEG-TS. A broadcast is passed on. mpv on Linux takes every kind of piece as it comes.
- The header of a copied MP4 has an empty `sdtp` box, over which AVFoundation drops the picture. A clip, which is cut from such pieces, renames it (`ClipPieces`).
- A scene preview on the Top Shelf could only begin at the beginning, so a title from Emby has none.

## Both

- They obey the limits on profile and level they are given, so 10-bit H.264, which no Apple chip decodes, is converted.
