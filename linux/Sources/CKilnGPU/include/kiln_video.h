#ifndef KILN_VIDEO_H
#define KILN_VIDEO_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "kiln_gpu.h"

typedef struct kiln_video kiln_video;

enum {
    KILN_VIDEO_FRAME = 1 << 0,
    KILN_VIDEO_STATE = 1 << 1,
    KILN_VIDEO_LOADED = 1 << 2,
    KILN_VIDEO_ENDED = 1 << 3,
    KILN_VIDEO_FAILED = 1 << 4,
    KILN_VIDEO_SEEKED = 1 << 5,
    KILN_VIDEO_LOUDNESS = 1 << 6,
};

/** What the player reports, refreshed by `kiln_video_poll`. Times are seconds; `end_reason` is mpv's (0 eof, 2 stop, 4 error).
 * The loudness, in LUFS over the last 0.4 and 3 seconds, is what `kiln_video_request_loudness` last brought. */
typedef struct {
    double position;
    double duration;
    double cache_seconds;
    bool paused;
    bool buffering;
    bool seeking;
    bool muted;
    int width;
    int height;
    int end_reason;
    double loudness_momentary;
    double loudness_short_term;
    char hwdec[32];
    char error[256];
} kiln_video_state;

/** Creates libmpv on Kiln's Vulkan device with gpu-next rendering into linear BT.709 light (1.0 = 203 cd/m2), so frames
 * composite with the UI unchanged; hardware decoding on the same device. */
kiln_video *kiln_video_create(kiln_gpu *gpu, char *error, size_t error_size);
void kiln_video_destroy(kiln_video *video);

/** A file descriptor that becomes readable when mpv has events or a new frame; read it with `kiln_video_poll`. */
int kiln_video_wakeup_fd(kiln_video *video);

/** Drains mpv's events into `state` and returns what happened (KILN_VIDEO_*). */
uint32_t kiln_video_poll(kiln_video *video, kiln_video_state *state);

/** Renders the current frame into `target` (a renderable FP16 texture of the size the video should fill). */
bool kiln_video_render(kiln_video *video, kiln_gpu *gpu, kiln_tex *target);
/** Takes the frame mpv waits to have drawn without drawing it, so mpv goes on; a later render still draws that frame. */
void kiln_video_skip_frame(kiln_video *video);

/** Tells mpv a frame it rendered reached the screen, for its timing. */
void kiln_video_report_swap(kiln_video *video);

/** Runs an mpv command (`loadfile`, `seek`, `set`, ...) given as a NULL-terminated argument list. */
int kiln_video_command(kiln_video *video, const char **arguments);
int kiln_video_set_property(kiln_video *video, const char *name, const char *value);
/** Sets an mpv property, or runs an mpv command, without waiting for mpv's core thread, which a playing stream can keep
 * busy for hundreds of milliseconds. mpv runs such requests in the order they were made, but a request that waits can run
 * before them. A property mpv refuses is reported on stderr. */
void kiln_video_set_property_async(kiln_video *video, const char *name, const char *value);
void kiln_video_command_async(kiln_video *video, const char **arguments);
/** Asks for the loudness the filter labelled `loudness` last measured, without waiting for mpv; `kiln_video_poll` reports
 * the answer as KILN_VIDEO_LOUDNESS, or nothing when no such filter has measured yet. */
void kiln_video_request_loudness(kiln_video *video);
/** Reads an mpv property as text into `value` (`size` bytes); false when mpv has no such property now. */
bool kiln_video_get_property(kiln_video *video, const char *name, char *value, size_t size);
/** The mpv demuxer cache's end and the last timestamp it demuxed, in seconds on the stream's clock; false when mpv has
 * neither now (no cache, or a file that ended). */
bool kiln_video_get_cache_timestamps(kiln_video *video, double *end, double *timestamp);

/** The level of Kiln's master audio bus as the two meters labelled `meter` and `demand` last published it: each channel's
 * loudest sample and RMS in dBFS, silence reading as -infinity, and what Volume Boost asked for ahead of its limiter,
 * which passes 0 dBFS. `channels` is the highest number either meter published, and channels past 8 are dropped. */
typedef struct {
    bool available;
    bool has_demand;
    int channels;
    double peak[8];
    double rms[8];
    double demand[8];
} kiln_audio_levels;

/** Reads what the master bus's meters last published into `levels`; false when no meter runs, which is the case with no
 * audio filter chain, with a bitstream passed through untouched, and between files. */
bool kiln_video_audio_levels(kiln_video *video, kiln_audio_levels *levels);

#endif
