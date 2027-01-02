# Original Files

Crucible on iPhone, iPad, Mac and Apple TV opens the files the system's player cannot: Matroska, DTS, TrueHD, Blu-ray subtitles. The file is read from the server as it is and repackaged on the device while it plays; the picture is never touched and the server converts nothing. Part of Crucible Pro. On Linux mpv plays everything anyway.

## The parts

| Part | What it does |
| --- | --- |
| `OriginalFiles` (CrucibleCore) | The rules: which files the engine takes, whether it is installed, unlocked and switched on, and which files it has refused. |
| `OriginalFile` (CrucibleMedia) | What a playback session knows of an open file. The session adopts its `AVPlayer`, so clock, seeking, Up Next, Watch Together and everything else work as they do on any stream. |
| `PlaybackSession+Original` | Opens it, follows it and gives it back. |
| `DrawnSubtitleView` | Draws every subtitle of such a file over the film, text in the viewer's caption style and a disc's pictures where the disc had them. |
| `CrucibleEngine` | The one target that knows [AetherEngine](https://github.com/superuser404notfound/AetherEngine). `OriginalFileEngine.install()` puts it in place at launch. |

An app without the engine, a viewer without Pro and a file the engine refuses all go to the server's converter, as before. A refusal is remembered until the app starts again. A session that began on the converter stays there.

What an Emby server has is opened here for everybody, with or without Pro: Apple's player loses its place in the pieces Emby makes of a file it does not convert (`docs/STREAMS.md`).

A download is the file itself where the engine or the system opens it, so it has every language and every subtitle offline too (`DownloadedFile`). It is opened the same way, from `LocalMediaServer`.

## Subtitles

The engine hands the app the lines and pictures, and the app draws them, because the system's own rendering has no pictures, no places and no colours. Where the app cannot draw, in Picture in Picture, over AirPlay and on a second screen, the engine's renditions take over (`PictureScreen`), and a disc's pictures are read into text there. An iPhone XS needs some 40 seconds for that.

The system's subtitle menu shows the chosen track ticked and can change it; `OriginalSubtitleMenu` finds the track a line of that menu stands for.

## What it keeps on the device

Up to 2 GB of the film that plays, 512 MB always left free, gone when playback ends. What a crash left behind goes when the next film is opened.

## What it costs

Measured on 2027-01-02 with the mock's film (1080p, DTS) in debug builds.

| | The engine | The server's converter |
| --- | --- | --- |
| From Play to the picture, iPhone XS | 0.3 to 0.5 s | under 0.1 s, loaded ahead |
| From Play to the picture, Mac | 0.2 to 0.3 s | under 0.1 s, loaded ahead |
| Processor while it plays, Mac | 11 % of one core | 10 % of one core |
| Memory, Mac | 347 MB | 266 MB |

The frameworks add 13 MB to the installed app and 6 MB to the download.

## Licences

AetherEngine is LGPL-3.0 with an exception for app stores, and FFmpeg comes as dynamic frameworks under LGPL-2.1. About lists every part with its licence in full (`Resources/Licenses`) and links the source of the very version in the app. `AcknowledgementsTests` fails when the engine's version in `Package.swift` and the one named there differ.

## Trying it

**A simulator has no hardware decoder, so the engine refuses every file there and the converter plays it.** That proves the way back and nothing else; the engine itself runs on a device.

- `OriginalFilesTests`: the rules, without a server.
- The mock server puts a Matroska film with DTS, TrueHD, Dolby Digital and four kinds of subtitles in the place of any title: `/mock/flags?original=1001`. Its clock is burned in, and every subtitle says its second. `torn=4002` describes a title the same way with a file nothing can open, for the way back to the converter between two episodes.
- A debug build against the mock asks for the engine with `CRUCIBLE_ENGINE=1`, or `talk` for every line the engine says in the app's log. `CRUCIBLE_WALK` has `seek`, `subtitle`, `sound` and `window` on iPhone, and `seek`, `track` and `sound` on Apple TV.
