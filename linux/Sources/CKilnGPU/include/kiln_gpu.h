#ifndef KILN_GPU_H
#define KILN_GPU_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

struct wl_display;
struct wl_surface;

typedef struct kiln_gpu kiln_gpu;
typedef struct kiln_tex kiln_tex;
typedef struct kiln_surface kiln_surface;

enum kiln_format {
    KILN_FORMAT_RGBA16F = 0,
    KILN_FORMAT_RGBA8 = 1,
    KILN_FORMAT_R8 = 2,
};

typedef struct {
    const char *name;
    kiln_tex *tex;
    bool nearest;
} kiln_sampler;

typedef struct {
    const char *name;
    int components;
    float value[4];
} kiln_uniform;

typedef struct {
    const char *name;
    int components;
} kiln_attribute;

typedef struct {
    void *instance;
    void *physical_device;
    void *device;
    void *graphics_queue;
    uint32_t graphics_family;
    void *get_instance_proc_addr;
    const void *features;
    const char *const *extensions;
    int num_extensions;
    uint32_t graphics_queue_flags;
} kiln_vulkan_handles;

/** Creates the Vulkan device (mpv's recipe: Vulkan Video decode queues, internally synchronised queues). With a Wayland
 * surface it picks a device that can present to it and returns that surface's swapchain in `first`; without one the
 * device is offscreen and takes no surfaces. Writes a reason into `error` on failure. */
kiln_gpu *kiln_gpu_create(struct wl_display *display, struct wl_surface *surface, kiln_surface **first, char *error, size_t error_size);
/** The same on an X11 window (`connection` is its `xcb_connection_t`), presenting FIFO since X11 has no frame callbacks. */
kiln_gpu *kiln_gpu_create_xcb(void *connection, uint32_t window, kiln_surface **first, char *error, size_t error_size);
void kiln_gpu_destroy(kiln_gpu *gpu);

/** An FP16 swapchain hinted as scRGB on another Wayland surface of the device's platform, so every window draws on one
 * device. NULL, with a reason in `error`, when the device was made for another platform or cannot present there. */
kiln_surface *kiln_surface_create(kiln_gpu *gpu, struct wl_display *display, struct wl_surface *surface, char *error, size_t error_size);
kiln_surface *kiln_surface_create_xcb(kiln_gpu *gpu, void *connection, uint32_t window, char *error, size_t error_size);
/** Destroys the swapchain and the Vulkan surface, so the window's connection under them can close while the device lives
 * on for the other windows. Presenting afterwards does nothing. */
void kiln_surface_release(kiln_gpu *gpu, kiln_surface *surface);
void kiln_surface_destroy(kiln_gpu *gpu, kiln_surface *surface);
/** Multiplies the light presented by `gain` (1 leaves it), and presents SDR (sRGB) rather than scRGB while `sdr`. */
void kiln_surface_set_output(kiln_surface *surface, float gain, bool sdr);
/** Two coloured lights over the presented picture: `inner` multiplies linear red, green and blue inside `front` times `reach`
 * pixels of (x, y) and `outer` multiplies them outside it, the one turning into the other over `edge` times `reach`. */
typedef struct kiln_light {
    float inner[3];
    float outer[3];
    float x, y;
    float reach;
    float front, edge;
} kiln_light;
/** Shines `light` on every picture presented from now on; NULL puts it out. */
void kiln_surface_set_light(kiln_surface *surface, const kiln_light *light);
/** Resizes the swapchain; width and height come back as the swapchain chose them. */
bool kiln_surface_resize(kiln_surface *surface, int *width, int *height);
/** Tells the compositor, through the swapchain's HDR metadata, the brightest the window's content gets (cd/m² on the
 * scRGB scale), so it does not tone-map content that already fits the screen. */
void kiln_surface_set_content_peak(kiln_surface *surface, float nits);
/** Presents the top-left `width` by `height` pixels of `source` into the top-left of the swapchain image; both may be
 * larger than the window, whose buffer the compositor crops to it. False when nothing reached the compositor. */
bool kiln_surface_present(kiln_gpu *gpu, kiln_surface *surface, kiln_tex *source, int width, int height);
/** GPU time of the window's passes since the last call, in milliseconds (a frame or two late). */
double kiln_surface_take_gpu_ms(kiln_gpu *gpu, kiln_surface *surface);
/** Counts the passes that follow, and takes their vertex memory, against `surface`'s frames, or the device's offscreen
 * frames when NULL, until the next call. */
void kiln_gpu_begin_frame(kiln_gpu *gpu, kiln_surface *surface);
/** Frees the Vulkan device and everything on it now, while the app quits, instead of leaving it to the driver's exit
 * handler: on NVIDIA that handler frees it in one call that holds the GPU for a tenth of a second or more, freezing the
 * compositor and the pointer with it. Textures created, uploaded or destroyed afterwards, from any thread, are refused
 * or only forgotten. False, leaving the device as it is, while an mpv player still decodes on it. */
bool kiln_gpu_shut_down(kiln_gpu *gpu);
const char *kiln_gpu_device_name(kiln_gpu *gpu);

/** Whether textures may be created, uploaded and destroyed from any thread (true on Vulkan). */
bool kiln_gpu_thread_safe(kiln_gpu *gpu);
kiln_vulkan_handles kiln_gpu_vulkan_handles(kiln_gpu *gpu);

/** Compiles shaders through a cache kept at `path` (loaded now, saved by `kiln_gpu_save_shader_cache` and on destroy), so
 * a pass compiled once never stalls a frame again, across launches too. Asking again for the path in use loads nothing. */
bool kiln_gpu_use_shader_cache(kiln_gpu *gpu, const char *path);
bool kiln_gpu_save_shader_cache(kiln_gpu *gpu);


kiln_tex *kiln_tex_create(kiln_gpu *gpu, int width, int height, enum kiln_format format, bool renderable);
void kiln_tex_destroy(kiln_gpu *gpu, kiln_tex *tex);
int kiln_tex_width(kiln_tex *tex);
int kiln_tex_height(kiln_tex *tex);
bool kiln_tex_upload(kiln_gpu *gpu, kiln_tex *tex, const void *pixels, size_t row_bytes);
/** Downloads as RGBA floats, top row first. */
bool kiln_tex_download(kiln_gpu *gpu, kiln_tex *tex, float *rgba);

typedef struct kiln_readback kiln_readback;

/** Starts copying `tex` into host memory without waiting; poll until it lands. For small textures read every frame (the
 * glass pyramid's smallest level, whose luminance picks light or dark glass). */
kiln_readback *kiln_tex_readback_begin(kiln_gpu *gpu, kiln_tex *tex);
/** Fills `rgba` (width * height * 4 floats) and returns true once the copy finished; false while it is in flight. */
bool kiln_readback_poll(kiln_gpu *gpu, kiln_readback *readback, float *rgba);
int kiln_readback_width(kiln_readback *readback);
int kiln_readback_height(kiln_readback *readback);
void kiln_readback_destroy(kiln_gpu *gpu, kiln_readback *readback);

/** The VkImage behind a renderable texture, held for an external user (mpv) until `kiln_tex_release_vulkan`. */
bool kiln_tex_hold_vulkan(kiln_gpu *gpu, kiln_tex *tex, void **image, void **view, uint32_t *format, uint32_t *layout);
/** Whether the GPU has finished what mpv last drew into a texture handed to it, so sampling it waits for nothing; true for
 * a texture mpv never drew into. */
bool kiln_tex_video_drawn(kiln_gpu *gpu, kiln_tex *tex);
void kiln_tex_release_vulkan(kiln_gpu *gpu, kiln_tex *tex, uint32_t layout);

/** Runs a full-screen (or `rect`) GLSL pass into `target`. `body` writes `color` (vec4); samplers and uniforms are
 * declared by name; gl_FragCoord is in target pixels. */
bool kiln_gpu_pass(kiln_gpu *gpu, kiln_tex *target, const char *header, const char *body,
                   const kiln_sampler *samplers, int sampler_count,
                   const kiln_uniform *uniforms, int uniform_count,
                   const float *rect, bool blend);

/** Draws `vertex_count` vertices as triangles into `target` with one GLSL pass: each vertex is `attributes` in order as
 * floats, the first the position in target pixels, the rest read by name in `body`, which writes `color` (vec4) as in
 * `kiln_gpu_pass`. Many primitives drawn in one call cost one pass. */
bool kiln_gpu_draw(kiln_gpu *gpu, kiln_tex *target, const char *header, const char *body,
                   const kiln_sampler *samplers, int sampler_count,
                   const kiln_attribute *attributes, int attribute_count,
                   const float *vertices, int vertex_count, bool blend);

/** GPU time of the offscreen passes since the last call, in milliseconds (a frame or two late). */
double kiln_gpu_take_gpu_ms(kiln_gpu *gpu);
void kiln_gpu_finish(kiln_gpu *gpu);

#endif
