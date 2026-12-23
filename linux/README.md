# Crucible for Linux

Install it on Arch from the AUR with `yay -S crucible-plex` (or `crucible-plex-git` for master), or anywhere else from the
`crucible-linux-X.Y.Z-x86_64.tar.zst` of the newest `linux-X.Y.Z` release on GitHub: unpack it and run its `install.sh`,
after which Settings › Software Update keeps it current. Its version follows the iPhone and Apple TV app's.

The Linux client's sources. Its targets are declared in the repository's root `Package.swift` (on Linux only), so they
reach CrucibleCore's package-level API. Design and plan: `../docs/LINUX.md`.

- `Kiln`: the UI engine. The Wayland window (`CKiln`, with xkbcommon keys and touchpad scroll frames), the GPU layer on
  libplacebo and Vulkan (`CKilnGPU`), Pango text (`CKilnText`), JPEG, PNG, WebP and SVG decoding (`CKilnImage`), views,
  focus, animation, scrolling and Liquid Glass.
- `CrucibleUI`: the Apple TV design system on Kiln: tokens, cards, shelves, grids, backdrop, hero, buttons, chips, the
  glass tab bar, rows and states.
- `crucible`: the app. Sign-in through plex.tv in the browser (code and QR code for another device), server choice,
  Home, Discover (Trakt's charts, For You, search, title and person pages, the Trakt watchlist and Seerr requests),
  the libraries, title pages, Search, You, Live TV (the guide in `CrucibleUI/Guide`, its screens in
  `Sources/CrucibleApp/LiveTV`) and the player (libmpv's gpu-next on Kiln's Vulkan device).
  Watch cards (`Sources/CrucibleApp/WatchCard`) turn a watched title into a shareable card image — a 4:5 feed card, a
  9:16 story or a square — with its rating, a few words of the viewer's own, its look, and a scannable code to the
  title's page on Crucible's site; Ctrl+S saves it to Pictures and Ctrl+C copies the image. Shared links
  (`Sources/CrucibleApp/Shared/ShareLinks.swift`) are copied from any title or list and opened from the desktop, Open
  Link or a paste into Search.
  `linux/scripts/install.sh` builds it in release with a static Swift runtime and installs it to `~/.local/lib/crucible`
  with `~/.local/bin/crucible`, a desktop entry and the icon.
  `linux/scripts/steam-shortcut.py` (with Steam closed) adds `crucible --steam-deck` to Steam for Big Picture, with
  Steam Input's own gamepad templates. On a Steam Deck, `linux/scripts/steamdeck.sh install` builds against SteamOS's
  own packages in a container and installs over SSH, `linux/scripts/steam-library.py` adds it to the running Steam with
  its artwork, and `linux/scripts/steamdeck-bench.py` measures it in Game Mode (`../docs/LINUX.md` §9.1).
- `CrucibleWeb`: web video through yt-dlp, Linux only (`../docs/LINUX.md` §14): the runner, the stream picker, a
  channel's feed, the subscriptions inbox, SponsorBlock, the viewer's own library, the watch bar's arrangement and
  what the Shorts player decides. Live broadcasts play in the same player, with their read-only live chat docked on
  either side or above or below the picture at a size dragged live, its side kept per screen in Settings, and their
  automatic captions in the Subtitles menu, kept up as the broadcast speaks. A broadcast can be rewound within its
  stream's window and returned live with Go Live or G. Its screens are in
  `Sources/CrucibleApp/Web` (the watch room in `Web/Watch`, the Shorts player in `Web/Shorts`), and
  `CRUCIBLE_PLAY_LINK=<address>` plays one link in a bare player.
- `crucible-gallery`: every component with fixture content, in a window (keys 1 to 5 switch pages) or captured to PNG.
- `kiln-spike`: the P0 spike, an FP16 scRGB window with a glass tab bar over a moving HDR scene, printing timings.
- `Spikes/vulkan-video`: libmpv's `gpu-next` Vulkan render API on a Kiln-style device, with zero-copy decode.

From the repository root:

```bash
linux/scripts/build-mpv.sh                      # libmpv and libplacebo from linux/Vendor/mpv into linux/.build/mpv (once, about 35 s)
linux/scripts/build-accesskit.sh                # AccessKit (screen readers over AT-SPI) from linux/Vendor/accesskit, beside them (once, about 25 s)
export PKG_CONFIG_PATH=$PWD/linux/.build/mpv/lib/pkgconfig LD_LIBRARY_PATH=$PWD/linux/.build/mpv/lib
swift build --product crucible-gallery
linux/scripts/test.sh --filter 'KilnTests|CrucibleUITests'  # needs a Vulkan GPU; with no filter it runs Core too, its defaults kept out of ~/.config
.build/debug/crucible-gallery --capture /tmp/gallery --size 1600x900 --scale 1.5
.build/debug/crucible-gallery --bench --size 1920x1080 --scale 2
linux/scripts/make-test-media.sh                # HDR10 patches and a Dolby Vision 5 clip (needs ffmpeg with libx265 and dovi_tool)
linux/scripts/headless.sh .build/debug/kiln-spike --frames 300   # a private headless KWin, 3840x2160 unless KILN_WIDTH/KILN_HEIGHT say otherwise
```

Frame timing: `KILN_TRACE=/path/trace.txt crucible` writes a line per second of drawing and per burst of frames (CPU per
phase, GPU, compositor waits, input latency, and the text, symbols, textures and passes behind any frame over 12 ms), and
Ctrl+Shift+P shows the last second in a HUD. `KILN_PRESENT=fifo` swaps the mailbox swapchain for FIFO to compare, and
`KILN_PL_DEBUG=1` or `KILN_PL_TRACE=1` turn on libplacebo's debug or trace log (the trace names every GPU wait).

`linux/scripts/gen-protocols.sh` regenerates the Wayland protocol code in `Sources/CKiln/protocols` from `Protocols/*.xml`
(wayland-protocols and plasma-wayland-protocols, as vendored in their Rust crates 0.32.13 and 0.3.12).
