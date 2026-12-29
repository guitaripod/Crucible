#ifndef KILN_GPU_INTERNAL_H
#define KILN_GPU_INTERNAL_H

#include <pthread.h>
#include <stdatomic.h>
#include <vulkan/vulkan.h>
#include <libplacebo/dispatch.h>
#include <libplacebo/renderer.h>
#include <libplacebo/swapchain.h>
#include <libplacebo/vulkan.h>
#include <libplacebo/cache.h>

#define KILN_MAX_TIMERS 1024
#define KILN_VERTEX_FRAMES 4
#define KILN_VERTEX_BYTES (4u << 20)

struct kiln_tex {
    pl_tex tex;
    VkImageView view;
    VkSemaphore semaphore;
    uint64_t semaphore_value;
};

/** What one window's frames (or the device's offscreen frames) keep between passes: the GPU timers of the frame's passes
 * and the ring of host-mapped buffers their vertices go through. */
struct kiln_frame {
    pl_timer timers[KILN_MAX_TIMERS];
    int timer_count;
    int pass_index;
    double pending_ms;
    pl_buf vertex_bufs[KILN_VERTEX_FRAMES];
    int vertex_frame;
    size_t vertex_used;
    bool vertex_ready;
};

enum kiln_platform {
    KILN_PLATFORM_NONE = 0,
    KILN_PLATFORM_WAYLAND = 1,
    KILN_PLATFORM_XCB = 2,
};

struct kiln_surface {
    VkSurfaceKHR surface;
    pl_swapchain swapchain;
    float output_gain;
    kiln_light light;
    bool lit;
    bool sdr_output;
    bool released;
    struct kiln_frame frame;
    struct kiln_surface *next;
};

struct kiln_gpu {
    pl_log log;
    pl_vk_inst instance;
    enum kiln_platform platform;
    pl_vulkan vulkan;
    pl_gpu gpu;
    pl_dispatch dispatch;
    pl_renderer renderer;
    struct kiln_frame offscreen;
    struct kiln_frame *current;
    struct kiln_surface *surfaces;
    VkQueue graphics_queue;
    pl_cache shader_cache;
    char *shader_cache_path;
    int shader_cache_objects;
    pthread_rwlock_t lock;
    bool shut_down;
    atomic_int videos;
};

#endif
