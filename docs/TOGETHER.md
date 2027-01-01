# Watch Together

One title, several viewers, each with their own device and player, all at the same moment. Starting a group is part of Crucible Pro; joining is free.

## The parts

| Part | What it does |
| --- | --- |
| `Together` | The group this device is in. Every player tells it when a title begins and ends. |
| `TogetherFollower` | Keeps one player in step, whatever plays and whoever keeps the group. It reads wishes off the player: a pause nobody ordered was the viewer's, and is for everyone. |
| `TogetherLine` | The way the members hear of each other. There are two. |
| `SyncPlayLine` | A Jellyfin server keeps the group, in the words its own apps speak, so Jellyfin's page and apps are in the same group. On every platform. |
| `CallLine` | A FaceTime call keeps the group, for titles of any server. On iPhone, iPad, Mac and Apple TV. |

Plex took its groups away, and Emby never told others how to speak to its, so their titles need a call. A viewer who is in a call watches with the people in it even where the title's server keeps groups.

Places are always seconds into the title, times are seconds of this device's own steady clock (`TogetherClock.now`, the same as `CMClock.hostTimeClock`).

## Groups in a call

Everyone plays their own copy from their own server. `CalledTitle` carries the number the title has on the sender's server, which is all that friends of one server need, and the title's page on the site, by which `SharedTitles` finds the copy on any other.

The player is not handed to `AVPlayerPlaybackCoordinator`: a converted stream counts its own time, and only the place in the title is the same for everyone. `SharePlayCall` speaks to `AVDelegatingPlaybackCoordinator` instead. What that was seen to do without a session, on macOS 27, and what `CallRoom` in the tests therefore does too:

- Its commands come on a queue of its own.
- It says one thing at a time. While a command is unanswered, no other comes, and what this device asked for meanwhile is never repeated. `reapplyCurrentItemStateToPlaybackControlDelegate()` has it say where the group is (`recall`).
- Everything that runs is gathered first (`Buffering`, or `Seek` with `shouldBufferInAnticipationOfPlayback`), and `Play` follows once all are ready, or after some nine seconds. Someone alone waits those nine seconds, so `CallLine` gives the orders itself until company comes.
- With `pauseSnapsToMediaTimeOfOriginator` a pause may come as a `Seek` that is not to run on.
- `.playImmediately` changes none of this.

A group needs the `com.apple.developer.group-session` entitlement in the app and its profile. Simulators have no calls, so a real group takes two people with two devices.

## Trying it

- `TogetherFollowerTests`, `TogetherTests`, `SyncPlayNewsTests`, `TogetherCallTests`: no server needed.
- `TogetherLiveTests` and `WatchTogetherTests` (iPhone and Apple TV): a real Jellyfin server and a second viewer on it.
