/*
 * BB10Browser WPE/JSC porting shell.
 *
 * This is intentionally still a small Core Native Screen + EGL/GLES2 app.
 * The first porting gate is JavaScriptCore on QNX ARM32; this shell proves the
 * native window, event loop, input path, and text/status rendering that WPE will
 * eventually need.
 */

#include <bps/bps.h>
#include <bps/event.h>
#include <bps/navigator.h>
#include <bps/screen.h>
#include <screen/screen.h>

#include <EGL/egl.h>
#include <GLES2/gl2.h>

#include <dlfcn.h>
#include <errno.h>
#include <stdbool.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>

#include "bbutil.h"

#define APP_NAME "BB10Browser"
#define APP_VERSION "0.1.0"
#define JSC_STATUS_LEN 192
#define LOG_DIR "/accounts/1000/shared/misc/BB10browser"
#define DEBUG_LOG_FILE LOG_DIR "/debug.log"
#define TOUCH_LOG_FILE LOG_DIR "/touch.log"

typedef void *JSClassRef;
typedef void *JSGlobalContextRef;
typedef void *JSContextRef;
typedef void *JSStringRef;
typedef void *JSValueRef;
typedef void *JSObjectRef;

typedef JSGlobalContextRef (*JSGlobalContextCreateFn)(JSClassRef globalObjectClass);
typedef void (*JSGlobalContextReleaseFn)(JSGlobalContextRef ctx);
typedef JSStringRef (*JSStringCreateWithUTF8CStringFn)(const char *string);
typedef size_t (*JSStringGetUTF8CStringFn)(JSStringRef string, char *buffer, size_t bufferSize);
typedef void (*JSStringReleaseFn)(JSStringRef string);
typedef JSValueRef (*JSEvaluateScriptFn)(JSContextRef ctx, JSStringRef script, JSObjectRef thisObject,
        JSStringRef sourceURL, int startingLineNumber, JSValueRef *exception);
typedef JSStringRef (*JSValueToStringCopyFn)(JSContextRef ctx, JSValueRef value, JSValueRef *exception);

typedef struct {
    JSGlobalContextCreateFn global_context_create;
    JSGlobalContextReleaseFn global_context_release;
    JSStringCreateWithUTF8CStringFn string_create;
    JSStringGetUTF8CStringFn string_get_utf8;
    JSStringReleaseFn string_release;
    JSEvaluateScriptFn evaluate_script;
    JSValueToStringCopyFn value_to_string_copy;
} jsc_api_t;

typedef enum {
    PORT_GATE_NATIVE_SCREEN = 0,
    PORT_GATE_JSC,
    PORT_GATE_WPE,
    PORT_GATE_NETWORK,
    PORT_GATE_PRODUCT
} port_gate_t;

typedef struct {
    int touches;
    int moves;
    int releases;
    int keys;
    int last_x;
    int last_y;
    int last_gl_y;
    int last_touch_id;
    int last_touch_type;
    int last_pressure;
    int screen_width;
    int screen_height;
    unsigned long frames;
    bool exit_requested;
    bool jsc_smoke_ok;
    bool jsc_smoke_ran;
    char jsc_status[JSC_STATUS_LEN];
    char last_event[32];
    port_gate_t gate;
} app_state_t;

static screen_context_t g_screen_context;
static font_t *g_font;
static app_state_t g_state;
static FILE *g_debug_log;
static FILE *g_touch_log;

static long long now_ms(void)
{
    struct timespec ts;

    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
        return 0;
    }

    return ((long long)ts.tv_sec * 1000LL) + ((long long)ts.tv_nsec / 1000000LL);
}

static int mkdir_if_needed(const char *path)
{
    if (mkdir(path, 0777) == 0 || errno == EEXIST) {
        return 0;
    }

    return -1;
}

static void log_line(FILE *file, const char *tag, const char *format, va_list args)
{
    if (!file) {
        return;
    }

    fprintf(file, "[%lld] %s ", now_ms(), tag);
    vfprintf(file, format, args);
    fputc('\n', file);
    fflush(file);
}

static void app_log(const char *format, ...)
{
    va_list args;
    va_list stderr_args;

    va_start(args, format);
    va_copy(stderr_args, args);
    log_line(g_debug_log, "APP", format, args);
    fprintf(stderr, "APP: ");
    vfprintf(stderr, format, stderr_args);
    fputc('\n', stderr);
    va_end(stderr_args);
    va_end(args);
}

static void touch_log(const char *format, ...)
{
    va_list args;
    va_start(args, format);
    log_line(g_touch_log, "TOUCH", format, args);
    va_end(args);
}

static void open_app_logs(void)
{
    mkdir_if_needed("/accounts/1000/shared/misc");
    if (mkdir_if_needed(LOG_DIR) != 0) {
        fprintf(stderr, "APP: failed to create log dir %s: %s\n", LOG_DIR, strerror(errno));
        return;
    }

    g_debug_log = fopen(DEBUG_LOG_FILE, "a");
    if (!g_debug_log) {
        fprintf(stderr, "APP: failed to open %s: %s\n", DEBUG_LOG_FILE, strerror(errno));
    } else {
        setvbuf(g_debug_log, NULL, _IOLBF, 0);
    }

    g_touch_log = fopen(TOUCH_LOG_FILE, "a");
    if (!g_touch_log) {
        fprintf(stderr, "APP: failed to open %s: %s\n", TOUCH_LOG_FILE, strerror(errno));
    } else {
        setvbuf(g_touch_log, NULL, _IOLBF, 0);
    }

    app_log("log opened app=%s version=%s dir=%s", APP_NAME, APP_VERSION, LOG_DIR);
}

static void close_app_logs(void)
{
    app_log("log closing");

    if (g_touch_log) {
        fclose(g_touch_log);
        g_touch_log = NULL;
    }

    if (g_debug_log) {
        fclose(g_debug_log);
        g_debug_log = NULL;
    }
}

static const char *gate_name(port_gate_t gate)
{
    switch (gate) {
    case PORT_GATE_NATIVE_SCREEN:
        return "Gate 1: Native Screen/EGL smoke";
    case PORT_GATE_JSC:
        return "Gate 2: JavaScriptCore runtime smoke";
    case PORT_GATE_WPE:
        return "Gate 3 next: WebCore/WPE minimal";
    case PORT_GATE_NETWORK:
        return "Gate 4 next: HTTPS/TLS checks";
    case PORT_GATE_PRODUCT:
        return "Gate 5 next: single-tab shell";
    default:
        return "Unknown";
    }
}

static void set_jsc_status(app_state_t *state, bool ok, const char *format, ...)
{
    va_list args;

    state->jsc_smoke_ok = ok;

    va_start(args, format);
    vsnprintf(state->jsc_status, sizeof(state->jsc_status), format, args);
    va_end(args);

    state->jsc_smoke_ran = true;
    app_log("JSC_SMOKE_%s: %s", ok ? "OK" : "FAIL", state->jsc_status);
    fprintf(stderr, "JSC_SMOKE_%s: %s\n", ok ? "OK" : "FAIL", state->jsc_status);
}

static bool resolve_jsc_symbol(void *handle, const char *name, void **out, char *error, size_t error_size)
{
    void *symbol = NULL;
    const char *dl_error = NULL;

    dlerror();
    symbol = dlsym(handle, name);
    dl_error = dlerror();
    if (dl_error || !symbol) {
        snprintf(error, error_size, "missing symbol %s: %s", name, dl_error ? dl_error : "not found");
        return false;
    }

    *out = symbol;
    return true;
}

static bool load_jsc_api(void *handle, jsc_api_t *api, char *error, size_t error_size)
{
    void *symbol = NULL;

    memset(api, 0, sizeof(*api));

#define LOAD_JSC_SYMBOL(field, fn_type, exported_name) \
    do { \
        if (!resolve_jsc_symbol(handle, exported_name, &symbol, error, error_size)) { \
            return false; \
        } \
        api->field = (fn_type)symbol; \
    } while (0)

    LOAD_JSC_SYMBOL(global_context_create, JSGlobalContextCreateFn, "JSGlobalContextCreate");
    LOAD_JSC_SYMBOL(global_context_release, JSGlobalContextReleaseFn, "JSGlobalContextRelease");
    LOAD_JSC_SYMBOL(string_create, JSStringCreateWithUTF8CStringFn, "JSStringCreateWithUTF8CString");
    LOAD_JSC_SYMBOL(string_get_utf8, JSStringGetUTF8CStringFn, "JSStringGetUTF8CString");
    LOAD_JSC_SYMBOL(string_release, JSStringReleaseFn, "JSStringRelease");
    LOAD_JSC_SYMBOL(evaluate_script, JSEvaluateScriptFn, "JSEvaluateScript");
    LOAD_JSC_SYMBOL(value_to_string_copy, JSValueToStringCopyFn, "JSValueToStringCopy");

#undef LOAD_JSC_SYMBOL

    return true;
}

static void copy_js_string(const jsc_api_t *api, JSStringRef string, char *buffer, size_t buffer_size)
{
    if (!string || buffer_size == 0) {
        return;
    }

    buffer[0] = '\0';
    api->string_get_utf8(string, buffer, buffer_size);
    buffer[buffer_size - 1] = '\0';
}

static void run_jsc_runtime_smoke(app_state_t *state)
{
    static const char *library_candidates[] = {
        "libJavaScriptCore.so.1",
        "lib/libJavaScriptCore.so.1",
        "app/native/lib/libJavaScriptCore.so.1"
    };
    static const char *script =
        "(function(){"
        "const values=[1,2,3].flatMap((x)=>[x,x*x]);"
        "const maybe=({webkit:{port:'JSC'}}).webkit?.port?? 'missing';"
        "const big=40n+2n;"
        "class Gate{#value=42;value(){return this.#value;}}"
        "if(values.join(',')!=='1,1,2,4,3,9')throw new Error('array smoke failed');"
        "if(maybe!=='JSC')throw new Error('optional chaining failed');"
        "if(big!==42n)throw new Error('bigint failed');"
        "if(new Gate().value()!==42)throw new Error('private field failed');"
        "return 'JSC_SMOKE_OK values='+values.length+' bigint='+big.toString();"
        "})()";

    void *handle = NULL;
    const char *last_error = NULL;
    jsc_api_t api;
    JSGlobalContextRef context = NULL;
    JSStringRef source = NULL;
    JSValueRef exception = NULL;
    JSValueRef result = NULL;
    JSStringRef result_string = NULL;
    char error[256];
    char output[256];
    size_t i;

    output[0] = '\0';
    app_log("jsc smoke start");
    set_jsc_status(state, false, "starting");

    for (i = 0; i < sizeof(library_candidates) / sizeof(library_candidates[0]); i++) {
        app_log("jsc dlopen candidate=%s", library_candidates[i]);
        handle = dlopen(library_candidates[i], RTLD_NOW | RTLD_GLOBAL);
        if (handle) {
            app_log("jsc dlopen ok candidate=%s", library_candidates[i]);
            break;
        }

        last_error = dlerror();
        app_log("jsc dlopen failed candidate=%s error=%s",
                library_candidates[i], last_error ? last_error : "unknown");
    }

    if (!handle) {
        set_jsc_status(state, false, "dlopen failed: %s", last_error ? last_error : "unknown");
        return;
    }

    if (!load_jsc_api(handle, &api, error, sizeof(error))) {
        set_jsc_status(state, false, "%s", error);
        dlclose(handle);
        return;
    }
    app_log("jsc symbols resolved");

    context = api.global_context_create(NULL);
    if (!context) {
        set_jsc_status(state, false, "JSGlobalContextCreate returned NULL");
        dlclose(handle);
        return;
    }

    source = api.string_create(script);
    if (!source) {
        set_jsc_status(state, false, "JSStringCreateWithUTF8CString returned NULL");
        api.global_context_release(context);
        dlclose(handle);
        return;
    }

    result = api.evaluate_script((JSContextRef)context, source, NULL, NULL, 1, &exception);
    api.string_release(source);
    app_log("jsc evaluate returned result=%p exception=%p", result, exception);

    if (exception) {
        result_string = api.value_to_string_copy((JSContextRef)context, exception, NULL);
        copy_js_string(&api, result_string, output, sizeof(output));
        if (result_string) {
            api.string_release(result_string);
        }
        set_jsc_status(state, false, "exception: %s", output[0] ? output : "unknown");
        api.global_context_release(context);
        dlclose(handle);
        return;
    }

    if (!result) {
        set_jsc_status(state, false, "JSEvaluateScript returned NULL");
        api.global_context_release(context);
        dlclose(handle);
        return;
    }

    result_string = api.value_to_string_copy((JSContextRef)context, result, NULL);
    copy_js_string(&api, result_string, output, sizeof(output));
    if (result_string) {
        api.string_release(result_string);
    }

    if (strstr(output, "JSC_SMOKE_OK") != output) {
        set_jsc_status(state, false, "unexpected result: %s", output[0] ? output : "empty");
    } else {
        set_jsc_status(state, true, "%s", output);
    }

    api.global_context_release(context);
    dlclose(handle);
    app_log("jsc smoke end ok=%d", state->jsc_smoke_ok ? 1 : 0);
}

static void query_surface_size(app_state_t *state)
{
    EGLint width = 0;
    EGLint height = 0;

    eglQuerySurface(egl_disp, egl_surf, EGL_WIDTH, &width);
    eglQuerySurface(egl_disp, egl_surf, EGL_HEIGHT, &height);

    state->screen_width = width;
    state->screen_height = height;
}

static void draw_line(const char *text, int x, int y, float r, float g, float b)
{
    if (g_font) {
        bbutil_render_text(g_font, text, (float)x, (float)y, r, g, b, 1.0f);
    }
}

static void render_status(const app_state_t *state)
{
    char line[160];

    glViewport(0, 0, state->screen_width, state->screen_height);
    glClearColor(0.055f, 0.07f, 0.09f, 1.0f);
    glClear(GL_COLOR_BUFFER_BIT);

    draw_line(APP_NAME " " APP_VERSION, 28, state->screen_height - 52, 0.55f, 0.9f, 1.0f);
    draw_line("Core Native + Screen + EGL + GLES2", 28, state->screen_height - 92, 0.92f, 0.94f, 0.96f);
    draw_line("WPE/JSC first gate: keep native shell small and measurable.", 28, state->screen_height - 132, 0.78f, 0.84f, 0.9f);

    snprintf(line, sizeof(line), "Gate: %s%s", gate_name(state->gate),
            state->jsc_smoke_ok ? " passed" : "");
    draw_line(line, 28, state->screen_height - 196, 0.75f, 1.0f, 0.68f);

    snprintf(line, sizeof(line), "JSC: %s", state->jsc_status[0] ? state->jsc_status : "not run");
    draw_line(line, 28, state->screen_height - 236,
            state->jsc_smoke_ok ? 0.6f : 1.0f,
            state->jsc_smoke_ok ? 1.0f : 0.55f,
            state->jsc_smoke_ok ? 0.72f : 0.45f);

    snprintf(line, sizeof(line), "Surface: %dx%d", state->screen_width, state->screen_height);
    draw_line(line, 28, state->screen_height - 276, 0.86f, 0.89f, 0.92f);

    snprintf(line, sizeof(line), "Touch: %d down / %d move / %d up, raw=%d,%d gl-y=%d",
            state->touches, state->moves, state->releases,
            state->last_x, state->last_y, state->last_gl_y);
    draw_line(line, 28, state->screen_height - 316, 0.86f, 0.89f, 0.92f);

    snprintf(line, sizeof(line), "Last: %s id=%d type=%d pressure=%d, keys=%d, frame=%lu",
            state->last_event[0] ? state->last_event : "none",
            state->last_touch_id, state->last_touch_type, state->last_pressure,
            state->keys, state->frames);
    draw_line(line, 28, state->screen_height - 356, 0.86f, 0.89f, 0.92f);

    draw_line("Touch logging only. Gate state stays fixed for JSC regression checks.", 28, 80, 0.68f, 0.74f, 0.8f);

    bbutil_swap();
}

static const char *screen_event_type_name(int type)
{
    switch (type) {
    case SCREEN_EVENT_MTOUCH_PRETOUCH:
        return "MTOUCH_PRETOUCH";
    case SCREEN_EVENT_MTOUCH_TOUCH:
        return "MTOUCH_TOUCH";
    case SCREEN_EVENT_MTOUCH_MOVE:
        return "MTOUCH_MOVE";
    case SCREEN_EVENT_MTOUCH_RELEASE:
        return "MTOUCH_RELEASE";
    case SCREEN_EVENT_KEYBOARD:
        return "KEYBOARD";
    default:
        return "OTHER";
    }
}

static void handle_screen_event(bps_event_t *event, app_state_t *state)
{
    screen_event_t screen_event = screen_event_get_event(event);
    int type = 0;
    int position[2] = { 0, 0 };
    int touch_id = -1;
    int touch_type = -1;
    int pressure = -1;
    int position_rc = 0;
    int touch_id_rc = -1;
    int touch_type_rc = -1;
    int pressure_rc = -1;
    const char *type_name = NULL;

    screen_get_event_property_iv(screen_event, SCREEN_PROPERTY_TYPE, &type);
    position_rc = screen_get_event_property_iv(screen_event, SCREEN_PROPERTY_POSITION, position);
    touch_id_rc = screen_get_event_property_iv(screen_event, SCREEN_PROPERTY_TOUCH_ID, &touch_id);
    touch_type_rc = screen_get_event_property_iv(screen_event, SCREEN_PROPERTY_TOUCH_TYPE, &touch_type);
    pressure_rc = screen_get_event_property_iv(screen_event, SCREEN_PROPERTY_TOUCH_PRESSURE, &pressure);
    type_name = screen_event_type_name(type);

    snprintf(state->last_event, sizeof(state->last_event), "%s", type_name);

    switch (type) {
    case SCREEN_EVENT_MTOUCH_PRETOUCH:
        state->last_x = position[0];
        state->last_y = position[1];
        state->last_gl_y = state->screen_height - position[1];
        state->last_touch_id = touch_id;
        state->last_touch_type = touch_type;
        state->last_pressure = pressure;
        break;
    case SCREEN_EVENT_MTOUCH_TOUCH:
        state->touches++;
        state->last_x = position[0];
        state->last_y = position[1];
        state->last_gl_y = state->screen_height - position[1];
        state->last_touch_id = touch_id;
        state->last_touch_type = touch_type;
        state->last_pressure = pressure;
        break;
    case SCREEN_EVENT_MTOUCH_MOVE:
        state->moves++;
        state->last_x = position[0];
        state->last_y = position[1];
        state->last_gl_y = state->screen_height - position[1];
        state->last_touch_id = touch_id;
        state->last_touch_type = touch_type;
        state->last_pressure = pressure;
        break;
    case SCREEN_EVENT_MTOUCH_RELEASE:
        state->releases++;
        state->last_x = position[0];
        state->last_y = position[1];
        state->last_gl_y = state->screen_height - position[1];
        state->last_touch_id = touch_id;
        state->last_touch_type = touch_type;
        state->last_pressure = pressure;
        break;
    case SCREEN_EVENT_KEYBOARD:
        state->keys++;
        app_log("keyboard event keys=%d", state->keys);
        break;
    default:
        break;
    }

    if (type == SCREEN_EVENT_MTOUCH_PRETOUCH ||
            type == SCREEN_EVENT_MTOUCH_TOUCH ||
            type == SCREEN_EVENT_MTOUCH_MOVE ||
            type == SCREEN_EVENT_MTOUCH_RELEASE) {
        touch_log("type=%s(%d) pos_rc=%d raw=%d,%d gl=%d,%d touch_id=%d rc=%d touch_type=%d rc=%d pressure=%d rc=%d counts=%d/%d/%d gate=%s",
                type_name, type, position_rc, position[0], position[1],
                position[0], state->screen_height - position[1],
                touch_id, touch_id_rc, touch_type, touch_type_rc, pressure, pressure_rc,
                state->touches, state->moves, state->releases, gate_name(state->gate));
    }
}

static int initialize_native_shell(app_state_t *state)
{
    memset(state, 0, sizeof(*state));
    state->gate = PORT_GATE_JSC;
    state->last_touch_id = -1;
    state->last_touch_type = -1;
    state->last_pressure = -1;
    snprintf(state->jsc_status, sizeof(state->jsc_status), "not run");

    app_log("initialize start");
    if (screen_create_context(&g_screen_context, 0) != 0) {
        app_log("screen_create_context failed errno=%d %s", errno, strerror(errno));
        return EXIT_FAILURE;
    }
    app_log("screen context created");

    if (bps_initialize() != BPS_SUCCESS) {
        app_log("bps_initialize failed");
        return EXIT_FAILURE;
    }
    app_log("bps initialized");

    if (bbutil_init_egl(g_screen_context) != EXIT_SUCCESS) {
        app_log("bbutil_init_egl failed");
        return EXIT_FAILURE;
    }
    app_log("egl initialized");

    query_surface_size(state);
    app_log("surface size %dx%d", state->screen_width, state->screen_height);

    g_font = bbutil_load_font(BBUTIL_DEFAULT_FONT, 18, 72);
    if (!g_font) {
        app_log("bbutil_load_font failed; continuing without text");
    } else {
        app_log("font loaded");
    }

    if (screen_request_events(g_screen_context) != BPS_SUCCESS) {
        app_log("screen_request_events failed");
        return EXIT_FAILURE;
    }
    app_log("screen events requested");

    if (navigator_request_events(0) != BPS_SUCCESS) {
        app_log("navigator_request_events failed");
        return EXIT_FAILURE;
    }
    app_log("navigator events requested");

    navigator_rotation_lock(false);
    app_log("rotation unlocked");

    return EXIT_SUCCESS;
}

static void shutdown_native_shell(void)
{
    app_log("shutdown start");
    screen_stop_events(g_screen_context);

    if (g_font) {
        bbutil_destroy_font(g_font);
        g_font = NULL;
    }

    bbutil_terminate();
    bps_shutdown();

    if (g_screen_context) {
        screen_destroy_context(g_screen_context);
        g_screen_context = NULL;
    }
}

int main(int argc, char *argv[])
{
    (void)argc;
    (void)argv;

    open_app_logs();
    app_log("main start argc=%d", argc);

    if (initialize_native_shell(&g_state) != EXIT_SUCCESS) {
        shutdown_native_shell();
        close_app_logs();
        return EXIT_FAILURE;
    }

    query_surface_size(&g_state);
    render_status(&g_state);
    g_state.frames++;
    app_log("first frame rendered before jsc smoke");

    run_jsc_runtime_smoke(&g_state);
    render_status(&g_state);
    g_state.frames++;
    app_log("post-jsc frame rendered");

    while (!g_state.exit_requested) {
        bps_event_t *event = NULL;

        for (;;) {
            if (bps_get_event(&event, 0) != BPS_SUCCESS) {
                app_log("bps_get_event failed");
                break;
            }

            if (!event) {
                break;
            }

            const int domain = bps_event_get_domain(event);
            const int code = bps_event_get_code(event);

            if (domain == screen_get_domain()) {
                handle_screen_event(event, &g_state);
            } else if (domain == navigator_get_domain() && code == NAVIGATOR_EXIT) {
                g_state.exit_requested = true;
            }
        }

        query_surface_size(&g_state);
        render_status(&g_state);
        g_state.frames++;
    }

    shutdown_native_shell();
    close_app_logs();
    return EXIT_SUCCESS;
}
