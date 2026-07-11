/*
 * Minimal BB10 WPE backend.
 *
 * This satisfies libwpe's loader contract:
 *
 *   _wpe_loader_interface
 *   _wpe_renderer_host_interface
 *   _wpe_renderer_backend_egl_interface
 *   _wpe_renderer_backend_egl_target_interface
 *
 * It creates a private QNX Screen window for WPE's EGL renderer. The current
 * Gate 3C smoke only needs WebProcess to get a real native window/surface so
 * local HTML can run far enough to update the title.
 */

#include <EGL/egl.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <unistd.h>
#include <screen/screen.h>

#define __WPE_H_INSIDE__
#define __WPE_EGL_H_INSIDE__
#include <wpe/wpe.h>
#include <wpe/wpe-egl.h>
#undef __WPE_EGL_H_INSIDE__
#undef __WPE_H_INSIDE__

#define BB10_BACKEND_RAM_PACING_MARKER "BB10_BACKEND_RAM_PACING_V1"
#define BB10_BACKEND_DEFAULT_PACING_FILE "/dev/shmem/bb10browser-pacing.txt"

typedef struct {
    int host_fd;
} BB10RendererHost;

typedef struct {
    int host_fd;
    EGLNativeDisplayType native_display;
    screen_context_t screen_context;
    void* egl_handle;
    void* glesv2_handle;
} BB10RendererBackendEGL;

typedef struct {
    struct wpe_renderer_backend_egl_target* target;
    int host_fd;
    int x;
    int y;
    uint32_t width;
    uint32_t height;
    EGLNativeWindowType native_window;
    screen_window_t screen_window;
    struct timespec last_frame_complete;
    struct timespec first_frame_complete;
    struct timespec last_pacing_check;
    int have_first_frame;
    int have_pacing_check;
    uint64_t frame_count;
    int min_frame_interval_ms;
    char pacing_file[128];
    int swap_interval_set;
    int swap_interval_attempts;
} BB10RendererTargetEGL;

static void bb10_log(const char* format, ...)
{
    va_list args;

    fprintf(stderr, "bb10-wpe-backend: ");
    va_start(args, format);
    vfprintf(stderr, format, args);
    va_end(args);
    fprintf(stderr, "\n");
}

/* Normal backend milestones were useful during the original port, but they
 * now add formatting and child-log traffic on every session. Keep them behind
 * one opt-in diagnostic switch; bb10_log remains reserved for real failures. */
static int bb10_diagnostic_trace_enabled(void)
{
    static int enabled = -1;
    if (enabled < 0) {
        const char* value = getenv("BB10_WPE_DIAGNOSTIC_TRACE");
        enabled = value && value[0] == '1';
    }
    return enabled;
}

static void bb10_trace(const char* format, ...)
{
    va_list args;

    if (!bb10_diagnostic_trace_enabled())
        return;
    fprintf(stderr, "bb10-wpe-backend: ");
    va_start(args, format);
    vfprintf(stderr, format, args);
    va_end(args);
    fprintf(stderr, "\n");
}

static int bb10_env_int(const char* name, int fallback)
{
    const char* value = getenv(name);
    char* end = NULL;
    long parsed = 0;

    if (!value || !value[0])
        return fallback;

    parsed = strtol(value, &end, 10);
    if (end == value || parsed < 0 || parsed > 8192)
        return fallback;

    return (int)parsed;
}

static int64_t bb10_timespec_diff_ms(const struct timespec* start, const struct timespec* end)
{
    int64_t sec = (int64_t)end->tv_sec - (int64_t)start->tv_sec;
    int64_t nsec = (int64_t)end->tv_nsec - (int64_t)start->tv_nsec;
    return sec * 1000 + nsec / 1000000;
}

/*
 * EGL swap-interval symbols are resolved lazily via dlsym(RTLD_DEFAULT, ...)
 * because libEGL is dlopened elsewhere with RTLD_GLOBAL. Function-pointer
 * typedefs keep the cast local and let us route through uintptr_t to avoid
 * -Werror pedantic object-to-function pointer cast warnings.
 */
typedef EGLDisplay (*bb10_egl_get_current_display_fn)(void);
typedef EGLBoolean (*bb10_egl_swap_interval_fn)(EGLDisplay, EGLint);

static void* bb10_renderer_host_create(void)
{
    BB10RendererHost* host = (BB10RendererHost*)calloc(1, sizeof(BB10RendererHost));
    if (!host)
        return 0;

    host->host_fd = -1;
    return host;
}

static void bb10_renderer_host_destroy(void* data)
{
    BB10RendererHost* host = (BB10RendererHost*)data;
    if (!host)
        return;

    if (host->host_fd >= 0)
        close(host->host_fd);
    free(host);
}

static int bb10_renderer_host_create_client(void* data)
{
    BB10RendererHost* host = (BB10RendererHost*)data;
    int fds[2] = { -1, -1 };

    if (!host)
        return -1;

    if (socketpair(AF_UNIX, SOCK_STREAM, 0, fds) != 0)
        return -1;

    if (host->host_fd >= 0)
        close(host->host_fd);
    host->host_fd = fds[0];

    return fds[1];
}

static struct wpe_renderer_host_interface bb10_renderer_host_interface = {
    bb10_renderer_host_create,
    bb10_renderer_host_destroy,
    bb10_renderer_host_create_client,
    0,
    0,
    0,
    0,
};

static void* bb10_renderer_backend_egl_create(int host_fd)
{
    BB10RendererBackendEGL* backend = (BB10RendererBackendEGL*)calloc(1, sizeof(BB10RendererBackendEGL));
    if (!backend)
        return 0;

    backend->host_fd = host_fd;
    backend->native_display = EGL_DEFAULT_DISPLAY;
    backend->egl_handle = dlopen("libEGL.so.1", RTLD_NOW | RTLD_GLOBAL);
    if (backend->egl_handle)
        bb10_trace("dlopen libEGL.so.1 RTLD_GLOBAL ok handle=%p", backend->egl_handle);
    else
        bb10_log("dlopen libEGL.so.1 RTLD_GLOBAL failed error=%s", dlerror());

    backend->glesv2_handle = dlopen("libGLESv2.so.1", RTLD_NOW | RTLD_GLOBAL);
    if (backend->glesv2_handle)
        bb10_trace("dlopen libGLESv2.so.1 RTLD_GLOBAL ok handle=%p", backend->glesv2_handle);
    else
        bb10_log("dlopen libGLESv2.so.1 RTLD_GLOBAL failed error=%s", dlerror());

    if (screen_create_context(&backend->screen_context, SCREEN_APPLICATION_CONTEXT) != 0) {
        bb10_log("screen_create_context failed errno=%d %s", errno, strerror(errno));
        if (backend->glesv2_handle)
            dlclose(backend->glesv2_handle);
        if (backend->egl_handle)
            dlclose(backend->egl_handle);
        free(backend);
        return 0;
    }

    bb10_trace("renderer backend created host_fd=%d screen_context=%p native_display=%p",
            host_fd, (void*)backend->screen_context, (void*)backend->native_display);
    return backend;
}

static void bb10_renderer_backend_egl_destroy(void* data)
{
    BB10RendererBackendEGL* backend = (BB10RendererBackendEGL*)data;
    if (!backend)
        return;

    if (backend->screen_context)
        screen_destroy_context(backend->screen_context);
    if (backend->glesv2_handle)
        dlclose(backend->glesv2_handle);
    if (backend->egl_handle)
        dlclose(backend->egl_handle);
    bb10_trace("renderer backend destroyed host_fd=%d", backend->host_fd);
    free(backend);
}

static EGLNativeDisplayType bb10_renderer_backend_egl_get_native_display(void* data)
{
    BB10RendererBackendEGL* backend = (BB10RendererBackendEGL*)data;
    return backend ? backend->native_display : EGL_DEFAULT_DISPLAY;
}

static uint32_t bb10_renderer_backend_egl_get_platform(void* data)
{
    (void)data;
    return 0;
}

static struct wpe_renderer_backend_egl_interface bb10_renderer_backend_egl_interface = {
    bb10_renderer_backend_egl_create,
    bb10_renderer_backend_egl_destroy,
    bb10_renderer_backend_egl_get_native_display,
    bb10_renderer_backend_egl_get_platform,
    0,
    0,
    0,
};

static void* bb10_renderer_target_egl_create(struct wpe_renderer_backend_egl_target* target, int host_fd)
{
    BB10RendererTargetEGL* egl_target = (BB10RendererTargetEGL*)calloc(1, sizeof(BB10RendererTargetEGL));
    const char* requested_pacing_file = getenv("BB10_WPE_PACING_FILE");
    if (!egl_target)
        return 0;

    egl_target->target = target;
    egl_target->host_fd = host_fd;
    egl_target->native_window = (EGLNativeWindowType)0;
    egl_target->screen_window = NULL;
    egl_target->have_first_frame = 0;
    egl_target->have_pacing_check = 0;
    egl_target->frame_count = 0;
    egl_target->swap_interval_set = 0;
    egl_target->swap_interval_attempts = 0;

    snprintf(egl_target->pacing_file, sizeof(egl_target->pacing_file), "%s",
            requested_pacing_file && requested_pacing_file[0] ?
            requested_pacing_file : BB10_BACKEND_DEFAULT_PACING_FILE);

    egl_target->min_frame_interval_ms = bb10_env_int("BB10_WPE_MIN_FRAME_MS", 33);
    if (egl_target->min_frame_interval_ms < 0)
        egl_target->min_frame_interval_ms = 0;
    if (egl_target->min_frame_interval_ms > 600)
        egl_target->min_frame_interval_ms = 600;

    bb10_trace("renderer target created marker=%s host_fd=%d target=%p min_frame_ms=%d pacing_file=%s",
            BB10_BACKEND_RAM_PACING_MARKER, host_fd, (void*)target,
            egl_target->min_frame_interval_ms, egl_target->pacing_file);
    return egl_target;
}

static void bb10_renderer_target_clear_window(BB10RendererTargetEGL* target)
{
    if (!target)
        return;

    if (target->screen_window) {
        screen_destroy_window(target->screen_window);
        target->screen_window = NULL;
    }
    target->native_window = (EGLNativeWindowType)0;
}

static void bb10_renderer_target_egl_destroy(void* data)
{
    BB10RendererTargetEGL* target = (BB10RendererTargetEGL*)data;
    if (!target)
        return;

    bb10_renderer_target_clear_window(target);
    bb10_trace("renderer target destroyed host_fd=%d frames=%llu",
            target->host_fd, (unsigned long long)target->frame_count);
    free(target);
}

static void bb10_renderer_target_egl_initialize(void* data, void* backend_data, uint32_t width, uint32_t height)
{
    BB10RendererTargetEGL* target = (BB10RendererTargetEGL*)data;
    BB10RendererBackendEGL* backend = (BB10RendererBackendEGL*)backend_data;
    int format = SCREEN_FORMAT_RGBX8888;
    int usage = SCREEN_USAGE_OPENGL_ES2 | SCREEN_USAGE_ROTATION;
    int sensitivity = SCREEN_SENSITIVITY_NEVER;
    int size[2];
    int position[2];
    int source_size[2];
    int visible = 1;
    int zorder = 50;
    char group_id[96];
    const char* requested_group = getenv("BB10_WPE_WINDOW_GROUP");
    const char* fallback_group = NULL;
    const char window_id[] = "BB10Browser-WPEView";
    const char* fail_step = NULL;

    if (!target || !backend || !backend->screen_context)
        return;

    target->x = bb10_env_int("BB10_WPE_WEB_X", 0);
    target->y = bb10_env_int("BB10_WPE_WEB_Y", 80);
    width = (uint32_t)bb10_env_int("BB10_WPE_WEB_WIDTH", width ? (int)width : 720);
    height = (uint32_t)bb10_env_int("BB10_WPE_WEB_HEIGHT", height ? (int)height : 640);
    if (width == 0)
        width = 720;
    if (height == 0)
        height = 640;

    target->width = width;
    target->height = height;

    bb10_renderer_target_clear_window(target);

    if (screen_create_window_type(&target->screen_window,
                backend->screen_context, SCREEN_CHILD_WINDOW) != 0) {
        bb10_log("screen_create_window_type child failed errno=%d %s", errno, strerror(errno));
        fail_step = "create-window";
        goto fail;
    }

    if (requested_group && requested_group[0]) {
        if (screen_join_window_group(target->screen_window, requested_group) != 0) {
            bb10_log("screen_join_window_group failed group=%s errno=%d %s",
                    requested_group, errno, strerror(errno));
            fail_step = "join-window-group";
            goto fail;
        } else {
            fallback_group = requested_group;
        }
    }

    if (!fallback_group) {
        snprintf(group_id, sizeof(group_id), "wpe-%ld", (long)getpid());
        if (screen_create_window_group(target->screen_window, group_id) != 0) {
            bb10_log("screen_create_window_group fallback failed group=%s errno=%d %s",
                    group_id, errno, strerror(errno));
            fail_step = "create-window-group";
            goto fail;
        }
        fallback_group = group_id;
    }

    if (screen_set_window_property_cv(target->screen_window, SCREEN_PROPERTY_ID_STRING,
                (int)strlen(window_id), window_id) != 0) {
        bb10_log("SCREEN_PROPERTY_ID_STRING failed errno=%d %s", errno, strerror(errno));
        fail_step = "id-string";
        goto fail;
    }

    if (screen_set_window_property_iv(target->screen_window, SCREEN_PROPERTY_FORMAT, &format) != 0) {
        bb10_log("SCREEN_PROPERTY_FORMAT failed errno=%d %s", errno, strerror(errno));
        fail_step = "format";
        goto fail;
    }

    if (screen_set_window_property_iv(target->screen_window, SCREEN_PROPERTY_USAGE, &usage) != 0) {
        bb10_log("SCREEN_PROPERTY_USAGE failed errno=%d %s", errno, strerror(errno));
        fail_step = "usage";
        goto fail;
    }

    if (screen_set_window_property_iv(target->screen_window, SCREEN_PROPERTY_SENSITIVITY, &sensitivity) != 0) {
        bb10_log("SCREEN_PROPERTY_SENSITIVITY failed errno=%d %s", errno, strerror(errno));
        fail_step = "sensitivity";
        goto fail;
    }

    /* b46: BB10_WPE_RENDER_DOWNSCALE=N renders the page into a 1/N-size
     * buffer and lets the screen compositor upscale it to the display rect.
     * The 2012 driver dies under full-resolution tile churn (upload failures
     * explode minutes after a heavy page settles); a half-resolution buffer
     * cuts the per-tile upload volume and the compositor's pixel load 4x —
     * the same strategy proven on this hardware by other WPE ports. WebKit
     * already lays the page out at the reduced size (the app shrinks the
     * view), so the BUFFER stays at view size; only the DISPLAYED rect
     * scales up. */
    {
        int scale_pct = bb10_env_int("BB10_WPE_RENDER_SCALE_PCT", 100);
        int display_size[2];
        if (scale_pct < 100)
            scale_pct = 100;
        if (scale_pct > 400)
            scale_pct = 400;
        size[0] = (int)width;
        size[1] = (int)height;
        display_size[0] = (int)width * scale_pct / 100;
        display_size[1] = (int)height * scale_pct / 100;
        if (scale_pct != 100)
            bb10_trace("render-scale pct=%d buffer=%ux%u display=%dx%d",
                    scale_pct, width, height, display_size[0], display_size[1]);
        source_size[0] = (int)width;
        source_size[1] = (int)height;
        position[0] = target->x;
        position[1] = target->y;
        if (screen_set_window_property_iv(target->screen_window, SCREEN_PROPERTY_BUFFER_SIZE, size) != 0) {
            bb10_log("SCREEN_PROPERTY_BUFFER_SIZE failed %dx%d errno=%d %s",
                    size[0], size[1], errno, strerror(errno));
            fail_step = "buffer-size";
            goto fail;
        }
        if (screen_set_window_property_iv(target->screen_window, SCREEN_PROPERTY_SOURCE_SIZE, source_size) != 0) {
            bb10_log("SCREEN_PROPERTY_SOURCE_SIZE failed %dx%d errno=%d %s",
                    source_size[0], source_size[1], errno, strerror(errno));
            fail_step = "source-size";
            goto fail;
        }
        if (screen_set_window_property_iv(target->screen_window, SCREEN_PROPERTY_SIZE, display_size) != 0) {
            bb10_log("SCREEN_PROPERTY_SIZE failed %dx%d errno=%d %s",
                    display_size[0], display_size[1], errno, strerror(errno));
            fail_step = "window-size";
            goto fail;
        }
    }
    if (screen_set_window_property_iv(target->screen_window, SCREEN_PROPERTY_POSITION, position) != 0) {
        bb10_log("SCREEN_PROPERTY_POSITION failed %d,%d errno=%d %s",
                position[0], position[1], errno, strerror(errno));
        fail_step = "position";
        goto fail;
    }
    if (screen_set_window_property_iv(target->screen_window, SCREEN_PROPERTY_ZORDER, &zorder) != 0) {
        bb10_log("SCREEN_PROPERTY_ZORDER failed errno=%d %s", errno, strerror(errno));
        fail_step = "zorder";
        goto fail;
    }

    if (screen_create_window_buffers(target->screen_window, 2) != 0) {
        bb10_log("screen_create_window_buffers failed errno=%d %s", errno, strerror(errno));
        fail_step = "create-buffers";
        goto fail;
    }

    if (screen_set_window_property_iv(target->screen_window, SCREEN_PROPERTY_VISIBLE, &visible) != 0) {
        bb10_log("SCREEN_PROPERTY_VISIBLE failed errno=%d %s", errno, strerror(errno));
        fail_step = "visible";
        goto fail;
    }

    target->native_window = (EGLNativeWindowType)target->screen_window;
    bb10_trace("GATE6_WEBVIEW_GEOMETRY position=%d,%d buffer=%dx%d source=%dx%d window=%dx%d group=%s",
            position[0], position[1], size[0], size[1],
            source_size[0], source_size[1], size[0], size[1], fallback_group);
    bb10_trace("GATE6_WINDOW_VISIBLE visible=%d zorder=%d window=%p native_window=%p",
            visible, zorder, (void*)target->screen_window, (void*)target->native_window);
    return;

fail:
    bb10_log("GATE6_WINDOW_INIT_FAIL step=%s window=%p errno=%d %s",
            fail_step ? fail_step : "unknown",
            (void*)target->screen_window,
            errno,
            strerror(errno));
    bb10_renderer_target_clear_window(target);
}

static EGLNativeWindowType bb10_renderer_target_egl_get_native_window(void* data)
{
    BB10RendererTargetEGL* target = (BB10RendererTargetEGL*)data;
    return target ? target->native_window : (EGLNativeWindowType)0;
}

static void bb10_renderer_target_egl_resize(void* data, uint32_t width, uint32_t height)
{
    BB10RendererTargetEGL* target = (BB10RendererTargetEGL*)data;
    if (!target)
        return;

    target->x = bb10_env_int("BB10_WPE_WEB_X", target->x);
    target->y = bb10_env_int("BB10_WPE_WEB_Y", target->y);
    width = width ? width : target->width;
    height = height ? height : target->height;
    if (width == 0)
        width = 720;
    if (height == 0)
        height = 640;

    target->width = width;
    target->height = height;
    if (target->screen_window) {
        int scale_pct = bb10_env_int("BB10_WPE_RENDER_SCALE_PCT", 100);
        int size[2] = { (int)width, (int)height };
        int display_size[2];
        int source_size[2] = { (int)width, (int)height };
        int position[2] = { target->x, target->y };
        if (scale_pct < 100)
            scale_pct = 100;
        if (scale_pct > 400)
            scale_pct = 400;
        display_size[0] = (int)width * scale_pct / 100;
        display_size[1] = (int)height * scale_pct / 100;
        if (screen_set_window_property_iv(target->screen_window, SCREEN_PROPERTY_BUFFER_SIZE, size) != 0)
            bb10_log("resize SCREEN_PROPERTY_BUFFER_SIZE failed %ux%u errno=%d %s",
                    width, height, errno, strerror(errno));
        if (screen_set_window_property_iv(target->screen_window, SCREEN_PROPERTY_SOURCE_SIZE, source_size) != 0)
            bb10_log("resize SCREEN_PROPERTY_SOURCE_SIZE failed %ux%u errno=%d %s",
                    width, height, errno, strerror(errno));
        if (screen_set_window_property_iv(target->screen_window, SCREEN_PROPERTY_SIZE, display_size) != 0)
            bb10_log("resize SCREEN_PROPERTY_SIZE failed %ux%u errno=%d %s",
                    width, height, errno, strerror(errno));
        if (screen_set_window_property_iv(target->screen_window, SCREEN_PROPERTY_POSITION, position) != 0)
            bb10_log("resize SCREEN_PROPERTY_POSITION failed %d,%d errno=%d %s",
                    position[0], position[1], errno, strerror(errno));
        bb10_trace("GATE6_WEBVIEW_RESIZE position=%d,%d size=%ux%u",
                position[0], position[1], width, height);
    }
}

static void bb10_renderer_target_egl_frame_will_render(void* data)
{
    BB10RendererTargetEGL* target = (BB10RendererTargetEGL*)data;
    void* get_display_sym = NULL;
    void* swap_interval_sym = NULL;
    bb10_egl_get_current_display_fn get_display = NULL;
    bb10_egl_swap_interval_fn swap_interval = NULL;
    EGLDisplay display = EGL_NO_DISPLAY;

    if (!target)
        return;

    /* Enforce vsync once it is actually available. Early calls can happen
     * before the EGL display is current, so retry instead of permanently
     * disabling vsync after the first miss. */
    if (target->swap_interval_set)
        return;
    target->swap_interval_attempts++;

    get_display_sym = dlsym(RTLD_DEFAULT, "eglGetCurrentDisplay");
    swap_interval_sym = dlsym(RTLD_DEFAULT, "eglSwapInterval");
    if (!get_display_sym || !swap_interval_sym) {
        if (target->swap_interval_attempts == 1 || (target->swap_interval_attempts % 60) == 0)
            bb10_log("swap-interval: eglGetCurrentDisplay=%p eglSwapInterval=%p unavailable attempt=%d",
                    get_display_sym, swap_interval_sym, target->swap_interval_attempts);
        return;
    }

    get_display = (bb10_egl_get_current_display_fn)(uintptr_t)get_display_sym;
    swap_interval = (bb10_egl_swap_interval_fn)(uintptr_t)swap_interval_sym;

    display = get_display();
    if (display == EGL_NO_DISPLAY) {
        if (target->swap_interval_attempts == 1 || (target->swap_interval_attempts % 60) == 0)
            bb10_log("swap-interval: no current EGL display attempt=%d",
                    target->swap_interval_attempts);
        return;
    }

    if (swap_interval(display, 1) == EGL_TRUE) {
        target->swap_interval_set = 1;
        bb10_trace("swap-interval: eglSwapInterval(display=%p, 1) ok", (void*)display);
    } else if (target->swap_interval_attempts == 1 || (target->swap_interval_attempts % 60) == 0) {
        bb10_log("swap-interval: eglSwapInterval(display=%p, 1) failed attempt=%d",
                (void*)display, target->swap_interval_attempts);
    }
}

static void bb10_renderer_target_egl_frame_rendered(void* data)
{
    BB10RendererTargetEGL* target = (BB10RendererTargetEGL*)data;
    struct timespec now;

    if (!target || !target->target)
        return;

    /* b50: completion-based backpressure. The 2012 driver's hang is
     * queue-depth sensitive — every removal of an accidental sync (frame
     * pacing, per-band upload checks) produced load-burst watchdog resets.
     * Force the compositor to wait until the GPU has fully executed this
     * frame before acking frame-complete, so at most one frame is ever in
     * flight. Rate then scales with real GPU speed instead of a timer.
     * BB10_WPE_GPU_FENCE=0 (gpu-fence.txt) disables. */
    {
        /* b54: BB10_WPE_GPU_FENCE is now an interval — 0 off, 1 every frame
         * (hard backpressure, lowest throughput), N every Nth frame. Lets
         * gpu-fence.txt trade paint throughput against queue depth without
         * a rebuild. */
        static int bb10_fence_interval = -1;
        static unsigned bb10_fence_counter;
        static void (*bb10_gl_finish)(void);
        if (bb10_fence_interval < 0) {
            bb10_fence_interval = bb10_env_int("BB10_WPE_GPU_FENCE", 1);
            if (bb10_fence_interval < 0)
                bb10_fence_interval = 0;
            if (bb10_fence_interval > 16)
                bb10_fence_interval = 16;
            if (bb10_fence_interval) {
                /* b51: RTLD_DEFAULT missed glFinish (WebKit reaches GL via
                 * the epoxy dispatcher, not global symbols). Open the driver
                 * library directly, same as the backend does at init. */
                bb10_gl_finish = (void (*)(void))(uintptr_t)dlsym(RTLD_DEFAULT, "glFinish");
                if (!bb10_gl_finish) {
                    void* gles = dlopen("libGLESv2.so.1", RTLD_NOW | RTLD_GLOBAL);
                    if (gles)
                        bb10_gl_finish = (void (*)(void))(uintptr_t)dlsym(gles, "glFinish");
                }
                bb10_trace("gpu-fence: interval=%d glFinish=%p",
                        bb10_fence_interval, (void*)(uintptr_t)bb10_gl_finish);
            } else {
                bb10_trace("gpu-fence: disabled by env");
            }
        }
        if (bb10_fence_interval && bb10_gl_finish &&
                (++bb10_fence_counter % (unsigned)bb10_fence_interval) == 0)
            bb10_gl_finish();
    }

    clock_gettime(CLOCK_MONOTONIC, &now);

    if (!target->have_first_frame) {
        target->first_frame_complete = now;
        target->have_first_frame = 1;
    } else if (target->min_frame_interval_ms > 0) {
        /* b40: the configured pacing was logged but never enforced — traces
         * show sustained ~25ms frames (40fps) even on an idle page, doubling
         * the GPU/driver load this old SoC has to absorb around the clock.
         * A bounded sleep here delays only the frame-complete ack, which is
         * the pacing point; it is not the old unbounded fsync stall. */
        int64_t since_last_ms =
            bb10_timespec_diff_ms(&target->last_frame_complete, &now);
        if (since_last_ms >= 0 && since_last_ms < target->min_frame_interval_ms) {
            int64_t sleep_ms = target->min_frame_interval_ms - since_last_ms;
            /* b49: the 8ms cap suggested by the audit effectively disabled
             * the 20fps throttle (50ms debt could never be paid) and b48
             * died seconds into the naver first-paint storm at full frame
             * rate. The full pacing sleep is load-bearing on this driver:
             * b44/b45 survived entire loads with it. Restore it.
             * b71: cap raised to 600 so the app's deep-idle band (500ms,
             * against the quiet idle killer) actually takes effect. */
            if (sleep_ms > 600)
                sleep_ms = 600;
            usleep((useconds_t)(sleep_ms * 1000));
            clock_gettime(CLOCK_MONOTONIC, &now);
        }
    }
    target->last_frame_complete = now;
    target->frame_count++;

    /* b63/b80: the app publishes its target interval through a per-session
     * /dev/shmem file. Poll by elapsed time so a 2fps deep-idle target can
     * still return to active speed within one frame after touch. */
    if (!target->have_pacing_check ||
            bb10_timespec_diff_ms(&target->last_pacing_check, &now) >= 250) {
        FILE* dyn = fopen(target->pacing_file, "r");
        target->last_pacing_check = now;
        target->have_pacing_check = 1;
        if (dyn) {
            int v = -1;
            if (fscanf(dyn, "%d", &v) == 1 && v >= 0 && v <= 600 &&
                    v != target->min_frame_interval_ms) {
                target->min_frame_interval_ms = v;
                bb10_trace("adaptive-pacing min_frame_ms=%d", v);
            }
            fclose(dyn);
        }
    }

    /* Keep one low-rate trace in child stderr. b78 routes that stream to RAM;
     * the former duplicate backend-trace.log flash write was a vm_pageio
     * trigger with no additional diagnostic value. */
    if (target->frame_count == 1 || (target->frame_count % 90) == 0) {
        int64_t elapsed_since_first =
            bb10_timespec_diff_ms(&target->first_frame_complete, &now);
        char line[160];
        int len = snprintf(line, sizeof(line),
                "frame=%llu interval_ms=%d elapsed_since_first_ms=%lld\n",
                (unsigned long long)target->frame_count,
                target->min_frame_interval_ms,
                (long long)elapsed_since_first);

        if (len > 0) {
            /* Strip trailing newline for the child stderr log line. */
            if (line[len - 1] == '\n')
                line[len - 1] = '\0';
            bb10_trace("backend-trace %s", line);
        }
    }

    wpe_renderer_backend_egl_target_dispatch_frame_complete(target->target);
}

static void bb10_renderer_target_egl_deinitialize(void* data)
{
    BB10RendererTargetEGL* target = (BB10RendererTargetEGL*)data;
    if (!target)
        return;

    bb10_renderer_target_clear_window(target);
    target->width = 0;
    target->height = 0;
    bb10_trace("renderer target deinitialized host_fd=%d", target->host_fd);
}

static struct wpe_renderer_backend_egl_target_interface bb10_renderer_backend_egl_target_interface = {
    bb10_renderer_target_egl_create,
    bb10_renderer_target_egl_destroy,
    bb10_renderer_target_egl_initialize,
    bb10_renderer_target_egl_get_native_window,
    bb10_renderer_target_egl_resize,
    bb10_renderer_target_egl_frame_will_render,
    bb10_renderer_target_egl_frame_rendered,
    bb10_renderer_target_egl_deinitialize,
    0,
    0,
    0,
};

static void* bb10_wpe_load_object(const char* object_name)
{
    if (!object_name)
        return 0;

    if (strcmp(object_name, "_wpe_renderer_host_interface") == 0)
        return &bb10_renderer_host_interface;
    if (strcmp(object_name, "_wpe_renderer_backend_egl_interface") == 0)
        return &bb10_renderer_backend_egl_interface;
    if (strcmp(object_name, "_wpe_renderer_backend_egl_target_interface") == 0)
        return &bb10_renderer_backend_egl_target_interface;

    return 0;
}

struct wpe_loader_interface _wpe_loader_interface = {
    bb10_wpe_load_object,
    0,
    0,
    0,
    0,
};
