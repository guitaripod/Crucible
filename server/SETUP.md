# Set up Crucible Server

Two minutes, on the computer that runs Plex Media Server. It asks you nothing.

## 1. Open Terminal

- **Mac**: press `⌘` and `Space`, type `Terminal`, press `Return`.
- **Linux**: open your terminal app.
- **Windows or a NAS**: Crucible Server runs there with Docker. Three lines start it and its log shows the code to scan:
  [the Docker steps](README.md#install). Then go on from step 3.

## 2. Paste this line and press Return

```sh
curl -fsSL https://raw.githubusercontent.com/guitaripod/Crucible/master/server/packaging/install.sh | sh
```

The button at the right edge of the box copies it. In Terminal, paste with `⌘V` (Mac) or `Ctrl+Shift+V` (Linux).

## 3. Scan the code with your iPhone or iPad

A moment later the window shows a square code. In Crucible, tap **Set Up** on the Crucible Server card (or
Settings › Crucible Server), tap **Scan Code** and point the camera at it.

That one scan signs Crucible Server in to Plex as you and pairs your device. The window says **All set** and you can
close it. Crucible Server keeps running by itself from then on.

No iPhone or iPad to hand? The window also shows a four-letter code: open [plex.tv/link](https://plex.tv/link) in a
browser and enter it there.

## What you get

- Skips that land on the exact frame an intro starts and ends.
- A Previously On before you press play, once a model is set ([the model](README.md#the-model)).
- Real titles, posters and fight cards for the videos in your Other Videos libraries.
- Live download progress on your Seerr requests, when qBittorrent runs on the same computer with its Web UI on
  ([request downloads](README.md#request-downloads)). Nothing to set up: `crucible-server downloads` says what it found.

It is free, and with a model on your own computer nothing leaves your network.

## More devices

Crucible on another iPhone, iPad or Apple TV finds the server by itself and offers to pair. Or run
`crucible-server pair` on the computer for a new code.

Want to be asked about every choice (who may use it, which model, the service)? Run `crucible-server setup --ask`.
Something not working? `crucible-server doctor` checks Plex, the model, ffmpeg, qBittorrent, the certificate and the service.
