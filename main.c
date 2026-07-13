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
#include <bps/navigator_invoke.h>
#include <bps/virtualkeyboard.h>
#include <bps/screen.h>
#include <screen/screen.h>

#include <EGL/egl.h>
#include <GLES2/gl2.h>

#include <glib-object.h>

#include <ctype.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <locale.h>
#include <math.h>
#include <signal.h>
#include <stdbool.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <sys/keycodes.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#include "bbutil.h"
#include "hangul.h"

#define APP_NAME "BB10Browser"
#define APP_VERSION "b119"
#define JSC_STATUS_LEN 192
#define WPE_STATUS_LEN 256
#define BROWSER_URL_LEN 384
#define BROWSER_STATUS_LEN 256
#define BROWSER_TITLE_LEN 160
#define LOG_DIR "/accounts/1000/shared/misc/BB10browser"
#define DEBUG_LOG_FILE LOG_DIR "/debug.log"
#define TOUCH_LOG_FILE LOG_DIR "/touch.log"
#define START_URL_FILE LOG_DIR "/start-url.txt"
#define MODE_FILE LOG_DIR "/mode.txt"
#define UA_FILE LOG_DIR "/ua.txt"
#define LANGUAGE_FILE LOG_DIR "/language.txt"
#define AUTO_REMOTE_FILE LOG_DIR "/auto-remote.txt"
#define DOM_PROBE_FILE LOG_DIR "/dom-probe.txt"
#define STARTUP_SMOKE_FILE LOG_DIR "/startup-smoke.txt"
#define RUNTIME_ENV_FILE LOG_DIR "/runtime.env"
#define TILE_COALESCE_FILE LOG_DIR "/tile-coalesce.txt"
#define ALLOW_HEAVY_JS_FILE LOG_DIR "/allow-heavy-js.txt"
#define MEM_GUARD_FILE LOG_DIR "/mem-guard.txt"
#define SANDBOX_START_URL_FILE "data/start-url.txt"
#define SANDBOX_MODE_FILE "data/mode.txt"
#define SANDBOX_UA_FILE "data/ua.txt"
#define SANDBOX_LANGUAGE_FILE "data/language.txt"
#define SANDBOX_AUTO_REMOTE_FILE "data/auto-remote.txt"
#define SANDBOX_DOM_PROBE_FILE "data/dom-probe.txt"
#define SANDBOX_STARTUP_SMOKE_FILE "data/startup-smoke.txt"
#define SANDBOX_RUNTIME_ENV_FILE "data/runtime.env"
#define SANDBOX_TILE_COALESCE_FILE "data/tile-coalesce.txt"
#define SANDBOX_ALLOW_HEAVY_JS_FILE "data/allow-heavy-js.txt"
#define SANDBOX_MEM_GUARD_FILE "data/mem-guard.txt"
#define SHARED_CA_CERT_FILE LOG_DIR "/cacert.pem"
#define SANDBOX_LOG_DIR "data/logs"
#define SANDBOX_DEBUG_LOG_FILE SANDBOX_LOG_DIR "/debug.log"
#define INPUT_BRIDGE_SCRIPT_FILE "assets/input-bridge.js"
#define INPUT_BRIDGE_SCRIPT_MAX_BYTES 32768
#define CONTENT_FILTER_RULES_FILE "assets/content-blocker.json"
#define CONTENT_FILTER_FALLBACK_RULES_FILE "assets/content-blocker-fallback.json"
#define CONTENT_FILTER_IDENTIFIER "bb10browser-general-20260713-83dea671"
#define CONTENT_FILTER_FALLBACK_IDENTIFIER "bb10browser-general-v2"
#define WEBFONT_FILTER_RULES_FILE "assets/webfont-blocker.json"
#define WEBFONT_FILTER_IDENTIFIER "bb10browser-webfont-v2"
#define FILTER_SOURCE_FILE LOG_DIR "/filter-source.txt"
#define FILTER_UPDATE_FILE LOG_DIR "/filter-update.txt"
#define FILTER_UPDATE_URL_FILE LOG_DIR "/filter-update-url.txt"
#define FILTER_UPDATE_MANIFEST_MAX_BYTES (16u * 1024u)
#define FILTER_UPDATE_RULES_MAX_BYTES (8u * 1024u * 1024u)
#define FILTER_UPDATE_INTERVAL_SECONDS (7u * 24u * 60u * 60u)
#define FILTER_UPDATE_BUNDLED_REVISION 2026071301ULL
#define FILTER_UPDATE_MANIFEST_TMP "/dev/shmem/bb10browser-filter-manifest.ini"
#define FILTER_UPDATE_RULES_TMP "/dev/shmem/bb10browser-filter-rules.json"
#define FILTER_UPDATE_MANIFEST_DESTINATION "file:///dev/shmem/bb10browser-filter-manifest.ini"
#define FILTER_UPDATE_RULES_DESTINATION "file:///dev/shmem/bb10browser-filter-rules.json"
#define RUNTIME_ENV_MAX_BYTES (64u * 1024u)
#define RUNTIME_ENV_MAX_ENTRIES 96
#define RUNTIME_ENV_KEY_BYTES 64
#define RUNTIME_ENV_VALUE_BYTES 512
/* BB10 exposes the real font repository below /base. The old /usr path made
 * the dedicated Hangul atlas fail and then rendered the DEL fallback glyph. */
#define BB10_INDICATOR_FONT "/base/usr/fonts/font_repository/monotype/malgun.ttf"

typedef struct {
    char key[RUNTIME_ENV_KEY_BYTES];
    char value[RUNTIME_ENV_VALUE_BYTES];
} runtime_env_entry_t;

static runtime_env_entry_t g_runtime_env_shared[RUNTIME_ENV_MAX_ENTRIES];
static runtime_env_entry_t g_runtime_env_sandbox[RUNTIME_ENV_MAX_ENTRIES];
static size_t g_runtime_env_shared_count;
static size_t g_runtime_env_sandbox_count;
static bool g_runtime_env_initialized;
static bool g_runtime_safe_mode;
static char g_runtime_profile[32] = "production-v1";

/* b78: where child (WebProcess/NetworkProcess) stdio logs live. Default RAM
 * (/dev/shmem) - flash-backed child logs kept feeding the devb-sdmmc
 * vm_pageio kernel bug even after b77 fixed the app-side storm.
 * child-log-dir.txt: "flash" restores data/logs, any other value = dir. */
static char g_child_log_dir[128] = "/dev/shmem";
#define WPE_PACING_PATH_LEN 128
static char g_wpe_pacing_file[WPE_PACING_PATH_LEN];
#define CWD_LOG_DIR "logs"
#define CWD_DEBUG_LOG_FILE CWD_LOG_DIR "/debug.log"
#define BROWSER_DEFAULT_URL "https://m.naver.com/"
#define BROWSER_REMOTE_TEST_URL "https://m.naver.com/"
#define BROWSER_NAVER_FALLBACK_URL "https://www.naver.com/"
#define BROWSER_MOBILE_UA "Mozilla/5.0 (Linux; Android 10; K; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36"
#define BROWSER_LEGACY_BB10_UA "Mozilla/5.0 (BB10; Touch) AppleWebKit/537.10+ (KHTML, like Gecko) Version/10.3.3.3216 Mobile Safari/537.10+"
#define BROWSER_UA_LEN 512
#define BROWSER_TOOLBAR_HEIGHT 80
#define BROWSER_DEFAULT_VIEW_WIDTH 720
#define BROWSER_DEFAULT_VIEW_HEIGHT 640
#define BROWSER_WEB_WINDOW_MAX 4
#define BROWSER_LOAD_TIMEOUT_MS 120000
#define BROWSER_DOM_PROBE_MAX 6
#define BROWSER_MEM_GUARD_DEFAULT_MB 400
/* Staged memory governor: keep usage inside a healthy band instead of letting
 * the page run until a hard cap kills it. */
#define BROWSER_GOV_CACHE_CLEAR_MB 800
#define BROWSER_GOV_SUSPEND_MB 680
#define BROWSER_GOV_RESUME_MB 720
#define BROWSER_GOV_INTERACTION_GRACE_MS 15000
#define BROWSER_GOV_POST_LOAD_GRACE_MS 60000
#define BROWSER_GOV_EDITOR_IDLE_GRACE_MS 60000
#define BROWSER_GOV_CACHE_CLEAR_INTERVAL_MS 30000
#define BROWSER_RECOVER_WINDOW_MS 60000
#define BROWSER_RECOVER_MAX_PER_WINDOW 2
#define BROWSER_MEM_GUARD_MIN_MB 400
#define DEBUG_LOG_BUFFER_BYTES 32768
#define TOUCH_LOG_BUFFER_BYTES 8192
#define RUNTIME_LOG_FLUSH_INTERVAL_MS 5000
#define GLIB_ACTIVITY_LOG_INTERVAL_MS 5000
/* b43: 1024 disabled WebKit's own trims entirely — the phone dies at the
 * system level long before a footprint reading approaches 1GB. 256MB puts
 * the conservative/strict trim thresholds where the runaway actually runs
 * (readings 70-140MB), so the engine self-regulates again. */
#define BROWSER_WEBPROC_MEM_LIMIT_MB 256
#define BROWSER_MEM_GUARD_RETRIP_MS 10000
#define BROWSER_MEM_GUARD_DEBOUNCE_MS 12000
#define BROWSER_MEM_GUARD_BUSY_DEBOUNCE_MS 30000
#define BROWSER_MEM_GUARD_EMERGENCY_MB 400

#ifndef KEYCODE_RETURN
#define KEYCODE_RETURN 13
#endif
#ifndef KEYCODE_BACKSPACE
#define KEYCODE_BACKSPACE 8
#endif
#ifndef KEYCODE_ESCAPE
#define KEYCODE_ESCAPE 27
#endif
#ifndef KEYCODE_MENU_ESCAPE
#define KEYCODE_MENU_ESCAPE 27
#endif
#ifndef KEYCODE_BB_ALT_KEY
#define KEYCODE_BB_ALT_KEY 0xF0E9
#endif
#define BB10_QNX_KEYCODE_RETURN 0xF00D
#define BB10_QNX_KEYCODE_BACKSPACE 0xF008
#define WPE_KEYSYM_RETURN 0xFF0D
#define WPE_KEYSYM_BACKSPACE 0xFF08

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
typedef bool (*WPELoaderInitFn)(const char *impl_library_name);
typedef const char *(*WPELoaderGetLoadedImplementationLibraryNameFn)(void);
typedef int (*WPERendererHostCreateClientFn)(void);
typedef void *(*WPERendererBackendEGLCreateFn)(int host_fd);
typedef void (*WPERendererBackendEGLDestroyFn)(void *backend);
typedef EGLNativeDisplayType (*WPERendererBackendEGLGetNativeDisplayFn)(void *backend);
typedef void *(*WPERendererBackendEGLTargetCreateFn)(int host_fd);
typedef void (*WPERendererBackendEGLTargetDestroyFn)(void *target);
typedef void (*WPERendererBackendEGLTargetInitializeFn)(void *target, void *backend, uint32_t width, uint32_t height);
typedef EGLNativeWindowType (*WPERendererBackendEGLTargetGetNativeWindowFn)(void *target);
struct wpe_view_backend;
struct wpe_view_backend_interface;
struct wpe_input_pointer_event;
struct wpe_input_axis_event;
struct wpe_input_touch_event;
typedef void *(*WPEViewBackendCreateWithBackendInterfaceFn)(const struct wpe_view_backend_interface *interface, void *data);
typedef void (*WPEViewBackendDestroyFn)(void *backend);
typedef void (*WPEViewBackendDispatchSetSizeFn)(void *backend, uint32_t width, uint32_t height);
typedef void (*WPEViewBackendDispatchSetDeviceScaleFactorFn)(void *backend, float scale_factor);
typedef void (*WPEViewBackendAddActivityStateFn)(void *backend, uint32_t flags);
typedef void (*WPEViewBackendDispatchPointerEventFn)(void *backend, struct wpe_input_pointer_event *event);
typedef void (*WPEViewBackendDispatchAxisEventFn)(void *backend, struct wpe_input_axis_event *event);
typedef void (*WPEViewBackendDispatchTouchEventFn)(void *backend, struct wpe_input_touch_event *event);
struct wpe_input_keyboard_event {
    uint32_t time;
    uint32_t key_code;
    uint32_t hardware_key_code;
    bool pressed;
    uint32_t modifiers;
};
typedef void (*WPEViewBackendDispatchKeyboardEventFn)(void *backend, struct wpe_input_keyboard_event *event);
typedef void *(*WebKitWebViewBackendNewFn)(void *wpe_backend, void *notify, void *data);
typedef void *(*WebKitWebContextNewFn)(void);
typedef void (*WebKitWebContextSetTLSErrorsPolicyFn)(void *context, int policy);
typedef void *(*WebKitWebViewNewFn)(void *backend);
typedef void *(*WebKitWebViewNewWithContextFn)(void *backend, void *context);
typedef unsigned long (*WebKitWebViewGetTypeFn)(void);
typedef void (*WebKitWebViewLoadHTMLFn)(void *view, const char *content, const char *base_uri);
typedef void (*WebKitWebViewLoadURIFn)(void *view, const char *uri);
typedef void *(*WebKitWebViewDownloadURIFn)(void *view, const char *uri);
typedef void (*WebKitDownloadSetDestinationFn)(void *download, const char *destination);
typedef void (*WebKitDownloadSetAllowOverwriteFn)(void *download, int allowed);
typedef void (*WebKitDownloadCancelFn)(void *download);
typedef void *(*WebKitDownloadGetResponseFn)(void *download);
typedef uint64_t (*WebKitDownloadGetReceivedDataLengthFn)(void *download);
typedef const char *(*WebKitURIResponseGetURIFn)(void *response);
typedef uint64_t (*WebKitURIResponseGetContentLengthFn)(void *response);
typedef unsigned int (*WebKitURIResponseGetStatusCodeFn)(void *response);
typedef const char *(*WebKitWebViewGetTitleFn)(void *view);
typedef const char *(*WebKitWebViewGetURIFn)(void *view);
typedef double (*WebKitWebViewGetEstimatedLoadProgressFn)(void *view);
typedef void (*WebKitWebViewReloadFn)(void *view);
typedef void (*WebKitWebViewSetZoomLevelFn)(void *view, double zoom_level);
typedef void (*WebKitWebViewGoBackFn)(void *view);
typedef void (*WebKitWebViewGoForwardFn)(void *view);
typedef int (*WebKitWebViewCanGoBackFn)(void *view);
typedef int (*WebKitWebViewCanGoForwardFn)(void *view);
typedef void *(*WebKitWebViewGetSettingsFn)(void *view);
typedef void *(*WebKitWebViewGetUserContentManagerFn)(void *view);
typedef void *(*WebKitUserStyleSheetNewFn)(const char *source,
        int injected_frames, int level,
        const char *const *allow_list, const char *const *block_list);
typedef void (*WebKitUserStyleSheetUnrefFn)(void *style_sheet);
typedef void (*WebKitUserContentManagerAddStyleSheetFn)(void *manager, void *style_sheet);
typedef void *(*WebKitUserScriptNewFn)(const char *source,
        int injected_frames, int injection_time,
        const char *const *allow_list, const char *const *block_list);
typedef void (*WebKitUserScriptUnrefFn)(void *script);
typedef void (*WebKitUserContentManagerAddScriptFn)(void *manager, void *script);
typedef void (*GAsyncReadyCallbackCompatFn)(void *source_object, void *result, void *user_data);
typedef void *(*WebKitUserContentFilterStoreNewFn)(const char *storage_path);
typedef void (*WebKitUserContentFilterStoreLoadFn)(void *store,
        const char *identifier, void *cancellable,
        GAsyncReadyCallbackCompatFn callback, void *user_data);
typedef void *(*WebKitUserContentFilterStoreLoadFinishFn)(void *store,
        void *result, GError **error);
typedef void (*WebKitUserContentFilterStoreSaveFromFileFn)(void *store,
        const char *identifier, void *file, void *cancellable,
        GAsyncReadyCallbackCompatFn callback, void *user_data);
typedef void *(*WebKitUserContentFilterStoreSaveFromFileFinishFn)(void *store,
        void *result, GError **error);
typedef void (*WebKitUserContentManagerAddFilterFn)(void *manager, void *filter);
typedef void (*WebKitUserContentFilterUnrefFn)(void *filter);
typedef void *(*GFileNewForPathFn)(const char *path);
typedef void (*WebKitSettingsSetUserAgentFn)(void *settings, const char *user_agent);
typedef void (*WebKitSettingsSetBoolFn)(void *settings, int enabled);
typedef void (*WebKitWebContextSetCacheModelFn)(void *context, int cache_model);
typedef void (*WebKitWebContextSetPreferredLanguagesFn)(void *context,
        const char *const *languages);
typedef void (*WebKitWebContextClearCacheFn)(void *context);
typedef void (*WebKitWebContextPrefetchDNSFn)(void *context, const char *hostname);
typedef void *(*WebKitNetworkSessionGetDefaultFn)(void);
typedef void *(*WebKitNetworkSessionGetCookieManagerFn)(void *session);
typedef void (*WebKitNetworkSessionPrefetchDNSFn)(void *session, const char *hostname);
typedef void (*WebKitCookieManagerSetPersistentStorageFn)(void *manager,
        const char *filename, int storage_type);
typedef void (*WebKitWebViewTerminateWebProcessFn)(void *view);
typedef GType (*WebKitInputMethodContextGetTypeFn)(void);
typedef void (*WebKitWebViewSetInputMethodContextFn)(void *view, void *context);
typedef void *(*WebKitInputMethodUnderlineNewFn)(unsigned int start_offset,
        unsigned int end_offset);
typedef void *(*WebKitMemoryPressureSettingsNewFn)(void);
typedef void (*WebKitMemoryPressureSettingsSetMemoryLimitFn)(void *settings, unsigned int memory_limit_mb);
typedef void (*WebKitMemoryPressureSettingsSetDoubleFn)(void *settings, double value);
typedef unsigned long (*WebKitWebContextGetTypeFn)(void);
typedef void *(*GObjectNewFn)(unsigned long object_type, const char *first_property_name, ...);
typedef void (*WebKitWebViewRunJavascriptFn)(void *view, const char *script, void *cancellable,
        GAsyncReadyCallbackCompatFn callback, void *user_data);
typedef void *(*WebKitWebViewRunJavascriptFinishFn)(void *view, void *result, void **error);
typedef void (*WebKitWebViewEvaluateJavascriptFn)(void *view, const char *script,
        long length, const char *world_name, const char *source_uri,
        void *cancellable, GAsyncReadyCallbackCompatFn callback, void *user_data);
typedef void *(*WebKitWebViewEvaluateJavascriptFinishFn)(void *view,
        void *result, void **error);
typedef void *(*WebKitJavascriptResultGetJSValueFn)(void *javascript_result);
typedef void (*WebKitJavascriptResultUnrefFn)(void *javascript_result);
typedef char *(*JSCValueToStringFn)(void *value);
typedef const char *(*WebKitConsoleMessageGetTextFn)(void *message);
typedef const char *(*WebKitConsoleMessageGetSourceIdFn)(void *message);
typedef unsigned int (*WebKitConsoleMessageGetLineFn)(void *message);
typedef int (*WebKitConsoleMessageGetLevelFn)(void *message);
typedef const char * const *(*WebKitFileChooserRequestGetMimeTypesFn)(void *request);
typedef int (*WebKitFileChooserRequestGetSelectMultipleFn)(void *request);
typedef void (*WebKitFileChooserRequestSelectFilesFn)(void *request,
        const char * const *files);
typedef void (*WebKitFileChooserRequestCancelFn)(void *request);
typedef int (*GMainContextIterationFn)(void *context, int may_block);
typedef unsigned long (*GSignalConnectDataFn)(void *instance, const char *detailed_signal,
        void *c_handler, void *data, void *destroy_data, int connect_flags);
typedef void (*GFreeFn)(void *mem);

typedef struct {
    unsigned int domain;
    int code;
    char *message;
} g_error_compat_t;

typedef int (*GetEntropyFn)(void *buffer, size_t length);
typedef ssize_t (*GetRandomFn)(void *buffer, size_t length, unsigned int flags);
typedef void (*Arc4RandomBufFn)(void *buffer, size_t length);

struct wpe_view_backend_interface {
    void *(*create)(void *data, struct wpe_view_backend *backend);
    void (*destroy)(void *data);
    void (*initialize)(void *data);
    int (*get_renderer_host_fd)(void *data);
    void (*_wpe_reserved0)(void);
    void (*_wpe_reserved1)(void);
    void (*_wpe_reserved2)(void);
    void (*_wpe_reserved3)(void);
};

enum {
    WPE_VIEW_ACTIVITY_STATE_VISIBLE = 1u << 0,
    WPE_VIEW_ACTIVITY_STATE_FOCUSED = 1u << 1,
    WPE_VIEW_ACTIVITY_STATE_IN_WINDOW = 1u << 2
};

enum wpe_input_pointer_modifier {
    WPE_INPUT_POINTER_MODIFIER_BUTTON1 = 1u << 20
};

enum wpe_input_pointer_event_type {
    WPE_INPUT_POINTER_EVENT_TYPE_NULL = 0,
    WPE_INPUT_POINTER_EVENT_TYPE_MOTION,
    WPE_INPUT_POINTER_EVENT_TYPE_BUTTON
};

struct wpe_input_pointer_event {
    enum wpe_input_pointer_event_type type;
    uint32_t time;
    int x;
    int y;
    uint32_t button;
    uint32_t state;
    uint32_t modifiers;
};

enum wpe_input_axis_event_type {
    WPE_INPUT_AXIS_EVENT_TYPE_NULL = 0,
    WPE_INPUT_AXIS_EVENT_TYPE_MOTION,
    WPE_INPUT_AXIS_EVENT_TYPE_MOTION_SMOOTH,
    WPE_INPUT_AXIS_EVENT_TYPE_MASK_2D = 1u << 16
};

struct wpe_input_axis_event {
    enum wpe_input_axis_event_type type;
    uint32_t time;
    int x;
    int y;
    uint32_t axis;
    int32_t value;
    uint32_t modifiers;
};

/* b57: precise 2D axis event — WebKit interprets these deltas as PIXELS
 * instead of wheel lines (~40px per unit), so scrolling tracks the finger. */
struct wpe_input_axis_2d_event {
    struct wpe_input_axis_event base;
    double x_axis;
    double y_axis;
};

enum wpe_input_touch_event_type {
    WPE_INPUT_TOUCH_EVENT_TYPE_NULL = 0,
    WPE_INPUT_TOUCH_EVENT_TYPE_DOWN,
    WPE_INPUT_TOUCH_EVENT_TYPE_MOTION,
    WPE_INPUT_TOUCH_EVENT_TYPE_UP
};

struct wpe_input_touch_event_raw {
    enum wpe_input_touch_event_type type;
    uint32_t time;
    int id;
    int32_t x;
    int32_t y;
};

struct wpe_input_touch_event {
    const struct wpe_input_touch_event_raw *touchpoints;
    uint64_t touchpoints_length;
    enum wpe_input_touch_event_type type;
    int32_t id;
    uint32_t time;
    uint32_t modifiers;
};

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

typedef enum {
    BROWSER_MODE_FULL_JS = 0,
    BROWSER_MODE_COMPAT_JS,
    BROWSER_MODE_SAFE_JS_OFF
} browser_mode_t;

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
    bool wpe_smoke_ok;
    bool wpe_smoke_ran;
    char jsc_status[JSC_STATUS_LEN];
    char wpe_status[WPE_STATUS_LEN];
    bool browser_ready;
    bool url_editing;
    int browser_profile;
    int browser_view_width;
    int browser_view_height;
    unsigned int browser_loads;
    long long browser_load_started_ms;
    bool browser_load_in_progress;
    bool browser_load_timed_out;
    int browser_load_progress_pct;
    long long browser_last_progress_refresh_ms;
    bool browser_naver_fallback_attempted;
    bool browser_auto_safe_attempted;
    bool browser_mode_configured;
    bool browser_ua_configured;
    bool browser_touch_active;
    bool browser_touch_moved;
    int browser_touch_last_x;
    int browser_touch_last_y;
    long long browser_touch_start_ms;
    int browser_touch_start_x;
    int browser_touch_start_y;
    bool browser_touch_slot_down[2];
    int browser_touch_slot_id[2];
    int browser_touch_slot_x[2];
    int browser_touch_slot_y[2];
    bool browser_pinch_active;
    bool browser_pinch_block_until_release;
    double browser_pinch_start_distance;
    int browser_pinch_start_magnify_pct;
    double browser_pinch_anchor_buffer_x;
    double browser_pinch_anchor_buffer_y;
    long long browser_pinch_last_apply_ms;
    int browser_screen_magnify_pct;
    int browser_screen_source_x;
    int browser_screen_source_y;
    int browser_screen_source_width;
    int browser_screen_source_height;
    screen_window_t browser_web_windows[BROWSER_WEB_WINDOW_MAX];
    int browser_web_window_count;
    bool browser_page_suspended;
    bool browser_engine_parked;
    bool browser_editor_active;
    bool browser_editor_rich;
    long long browser_editor_last_activity_ms;
    long long browser_governor_interaction_grace_until_ms;
    long long browser_last_cache_clear_ms;
    long long browser_last_memdump_ms;
    int browser_memdump_seq;
    long long browser_drain_anchor_ms;
    long long browser_drain_anchor_free_mb;
    long long browser_drain_hold_until_ms;
    long long browser_drain_stage1_ms;
    long long browser_drain_stage1_free_mb;
    int browser_drain_stage;
    long long browser_drain_ring_ms[8];
    long long browser_drain_ring_free[8];
    int browser_drain_ring_idx;
    bool browser_drain_policy_terminate;
    bool browser_drain_policy_suspend;
    long long browser_last_load_finish_ms;
    long long browser_perf_followup_due_ms;
    unsigned browser_post_load_probes;
    bool browser_repaint_nudge_pending;
    long long browser_poison_last_check_ms;
    bool browser_poison_declared;
    long long browser_last_touch_ms;
    bool browser_idle_paced;
    int browser_pacing_ms;
    bool browser_idle_hidden;
    int browser_poison_prev_fails;
    long long browser_storm_window_start_ms;
    int browser_storm_window_base;
    long long browser_storm_suspend_until_ms;
    int browser_storm_count;
    long long browser_vkb_resume_ms;
    bool browser_auto_recover;
    long long browser_recover_window_start_ms;
    int browser_recover_count;
    bool browser_load_committed;
    int browser_last_web_x;
    int browser_last_web_y;
    unsigned int browser_dom_probes;
    long long browser_last_dom_probe_ms;
    long long browser_last_heartbeat_ms;
    long long browser_last_memcheck_ms;
    long long browser_last_memlog_ms;
    long long browser_last_mem_guard_trip_ms;
    long long browser_mem_guard_low_since_ms;
    long long browser_mem_guard_lowest_mb;
    long long browser_prev_free_mb;
    int browser_mem_guard_mb;
    browser_mode_t browser_mode;
    char browser_ua[BROWSER_UA_LEN];
    char browser_url[BROWSER_URL_LEN];
    char browser_committed_url[BROWSER_URL_LEN];
    char browser_status[BROWSER_STATUS_LEN];
    char browser_title[BROWSER_TITLE_LEN];
    char last_event[32];
    port_gate_t gate;
} app_state_t;

static screen_context_t g_screen_context;
static font_t *g_font;
static font_t *g_indicator_font;
static app_state_t g_state;
static FILE *g_debug_log;
static FILE *g_touch_log;
static char g_debug_log_buffer[DEBUG_LOG_BUFFER_BYTES];
static char g_touch_log_buffer[TOUCH_LOG_BUFFER_BYTES];
static bool g_debug_log_dirty;
static bool g_touch_log_dirty;
static long long g_touch_move_last_log_ms;
static long long g_runtime_log_last_flush_ms;
static int g_crash_shared_fd = -1;
static int g_crash_sandbox_fd = -1;
static const char *g_runtime_debug_log_path;
static bool g_native_overlay_dirty = true;
/* b86: keep an opaque, light native cover above the child WebKit window
 * until the remote document reports a real first-contentful-paint. */
static bool g_loading_cover_visible = true;
/* Once real web content has been shown, later navigations keep that content
 * visible and report progress only in the persistent toolbar. */
static bool g_loading_cover_retired;
static bool g_loading_paint_probe_pending;
static long long g_loading_cover_started_ms;
static long long g_loading_paint_last_probe_ms;
static int g_loading_paint_probe_interval_ms = 500;
static unsigned int g_loading_cover_generation;
static bool g_native_surface_check_pending = true;
static unsigned long long g_native_loop_count;
static unsigned long long g_native_overlay_swap_count;
static unsigned long long g_native_overlay_skip_count;
static long long g_native_overlay_last_stats_ms;
static void *g_wpe_library_handle;
static void *g_wpe_core_handle;
static void *g_glib_handle;
static void *g_gobject_handle;
static GSignalConnectDataFn g_signal_connect_data_fn;
static void *g_wpe_view_backend;
static void *g_webkit_view_backend;
static void *g_webkit_context;
static void *g_webkit_view;
static GMainContextIterationFn g_main_context_iteration_fn;
static WebKitWebContextClearCacheFn g_webkit_web_context_clear_cache_fn;
static WebKitWebContextPrefetchDNSFn g_webkit_web_context_prefetch_dns_fn;
static WebKitWebContextSetPreferredLanguagesFn
    g_webkit_web_context_set_preferred_languages_fn;
static WebKitNetworkSessionGetDefaultFn g_webkit_network_session_get_default_fn;
static WebKitNetworkSessionGetCookieManagerFn
    g_webkit_network_session_get_cookie_manager_fn;
static WebKitNetworkSessionPrefetchDNSFn g_webkit_network_session_prefetch_dns_fn;
static WebKitCookieManagerSetPersistentStorageFn
    g_webkit_cookie_manager_set_persistent_storage_fn;
static void *g_webkit_network_session;
static WPEViewBackendAddActivityStateFn g_wpe_view_backend_add_activity_state_fn;
static WPEViewBackendAddActivityStateFn g_wpe_view_backend_remove_activity_state_fn;
static WPEViewBackendDispatchSetSizeFn g_wpe_view_backend_dispatch_set_size_fn;
static WPEViewBackendDispatchSetDeviceScaleFactorFn
    g_wpe_view_backend_dispatch_set_device_scale_factor_fn;
static WPEViewBackendDispatchPointerEventFn g_wpe_view_backend_dispatch_pointer_event_fn;
static WPEViewBackendDispatchAxisEventFn g_wpe_view_backend_dispatch_axis_event_fn;
static WPEViewBackendDispatchTouchEventFn g_wpe_view_backend_dispatch_touch_event_fn;
static WPEViewBackendDispatchKeyboardEventFn g_wpe_view_backend_dispatch_keyboard_event_fn;
static WebKitWebViewLoadHTMLFn g_webkit_web_view_load_html_fn;
static WebKitWebViewLoadURIFn g_webkit_web_view_load_uri_fn;
static WebKitWebViewDownloadURIFn g_webkit_web_view_download_uri_fn;
static WebKitDownloadSetDestinationFn g_webkit_download_set_destination_fn;
static WebKitDownloadSetAllowOverwriteFn g_webkit_download_set_allow_overwrite_fn;
static WebKitDownloadCancelFn g_webkit_download_cancel_fn;
static WebKitDownloadGetResponseFn g_webkit_download_get_response_fn;
static WebKitDownloadGetReceivedDataLengthFn
    g_webkit_download_get_received_data_length_fn;
static WebKitURIResponseGetURIFn g_webkit_uri_response_get_uri_fn;
static WebKitURIResponseGetContentLengthFn g_webkit_uri_response_get_content_length_fn;
static WebKitURIResponseGetStatusCodeFn g_webkit_uri_response_get_status_code_fn;
static WebKitWebViewGetTitleFn g_webkit_web_view_get_title_fn;
static WebKitWebViewGetURIFn g_webkit_web_view_get_uri_fn;
static WebKitWebViewGetEstimatedLoadProgressFn
    g_webkit_web_view_get_estimated_load_progress_fn;
static WebKitWebViewReloadFn g_webkit_web_view_reload_fn;
static WebKitWebViewSetZoomLevelFn g_webkit_web_view_set_zoom_level_fn;
static WebKitWebViewGoBackFn g_webkit_web_view_go_back_fn;
static WebKitWebViewGoForwardFn g_webkit_web_view_go_forward_fn;
static WebKitWebViewCanGoBackFn g_webkit_web_view_can_go_back_fn;
static WebKitWebViewCanGoForwardFn g_webkit_web_view_can_go_forward_fn;
static WebKitWebViewGetSettingsFn g_webkit_web_view_get_settings_fn;
static WebKitWebViewGetUserContentManagerFn g_webkit_web_view_get_user_content_manager_fn;
static WebKitUserStyleSheetNewFn g_webkit_user_style_sheet_new_fn;
static WebKitUserStyleSheetUnrefFn g_webkit_user_style_sheet_unref_fn;
static WebKitUserContentManagerAddStyleSheetFn
    g_webkit_user_content_manager_add_style_sheet_fn;
static WebKitUserScriptNewFn g_webkit_user_script_new_fn;
static WebKitUserScriptUnrefFn g_webkit_user_script_unref_fn;
static WebKitUserContentManagerAddScriptFn g_webkit_user_content_manager_add_script_fn;
static WebKitUserContentFilterStoreNewFn g_webkit_user_content_filter_store_new_fn;
static WebKitUserContentFilterStoreLoadFn g_webkit_user_content_filter_store_load_fn;
static WebKitUserContentFilterStoreLoadFinishFn
    g_webkit_user_content_filter_store_load_finish_fn;
static WebKitUserContentFilterStoreSaveFromFileFn
    g_webkit_user_content_filter_store_save_from_file_fn;
static WebKitUserContentFilterStoreSaveFromFileFinishFn
    g_webkit_user_content_filter_store_save_from_file_finish_fn;
static WebKitUserContentManagerAddFilterFn g_webkit_user_content_manager_add_filter_fn;
static WebKitUserContentFilterUnrefFn g_webkit_user_content_filter_unref_fn;
static GFileNewForPathFn g_file_new_for_path_fn;
static WebKitSettingsSetUserAgentFn g_webkit_settings_set_user_agent_fn;
static WebKitSettingsSetBoolFn g_webkit_settings_set_enable_javascript_fn;
static WebKitSettingsSetBoolFn g_webkit_settings_set_javascript_can_open_windows_automatically_fn;
static WebKitSettingsSetBoolFn g_webkit_settings_set_enable_webgl_fn;
static WebKitSettingsSetBoolFn g_webkit_settings_set_enable_webaudio_fn;
static WebKitSettingsSetBoolFn g_webkit_settings_set_enable_media_stream_fn;
static WebKitSettingsSetBoolFn g_webkit_settings_set_enable_mediasource_fn;
static WebKitSettingsSetBoolFn g_webkit_settings_set_enable_accelerated_2d_canvas_fn;
static WebKitSettingsSetBoolFn g_webkit_settings_set_enable_html5_database_fn;
static WebKitSettingsSetBoolFn g_webkit_settings_set_enable_html5_local_storage_fn;
static WebKitSettingsSetBoolFn g_webkit_settings_set_enable_offline_web_application_cache_fn;
static WebKitSettingsSetBoolFn g_webkit_settings_set_enable_page_cache_fn;
static WebKitSettingsSetBoolFn g_webkit_settings_set_enable_developer_extras_fn;
static WebKitSettingsSetBoolFn g_webkit_settings_set_enable_write_console_messages_to_stdout_fn;
static WebKitWebContextSetCacheModelFn g_webkit_web_context_set_cache_model_fn;
static WebKitWebViewTerminateWebProcessFn g_webkit_web_view_terminate_web_process_fn;
static WebKitInputMethodContextGetTypeFn g_webkit_input_method_context_get_type_fn;
static WebKitWebViewSetInputMethodContextFn g_webkit_web_view_set_input_method_context_fn;
static WebKitInputMethodUnderlineNewFn g_webkit_input_method_underline_new_fn;
static WebKitWebViewRunJavascriptFn g_webkit_web_view_run_javascript_fn;
static WebKitWebViewRunJavascriptFinishFn g_webkit_web_view_run_javascript_finish_fn;
static WebKitWebViewEvaluateJavascriptFn g_webkit_web_view_evaluate_javascript_fn;
static WebKitWebViewEvaluateJavascriptFinishFn
    g_webkit_web_view_evaluate_javascript_finish_fn;
static WebKitJavascriptResultGetJSValueFn g_webkit_javascript_result_get_js_value_fn;
static WebKitJavascriptResultUnrefFn g_webkit_javascript_result_unref_fn;
static JSCValueToStringFn g_jsc_value_to_string_fn;
static WebKitConsoleMessageGetTextFn g_webkit_console_message_get_text_fn;
static WebKitConsoleMessageGetSourceIdFn g_webkit_console_message_get_source_id_fn;
static WebKitConsoleMessageGetLineFn g_webkit_console_message_get_line_fn;
static WebKitConsoleMessageGetLevelFn g_webkit_console_message_get_level_fn;
static WebKitFileChooserRequestGetMimeTypesFn
    g_webkit_file_chooser_request_get_mime_types_fn;
static WebKitFileChooserRequestGetSelectMultipleFn
    g_webkit_file_chooser_request_get_select_multiple_fn;
static WebKitFileChooserRequestSelectFilesFn
    g_webkit_file_chooser_request_select_files_fn;
static WebKitFileChooserRequestCancelFn g_webkit_file_chooser_request_cancel_fn;
static void *g_webkit_file_chooser_request;
static void *g_native_input_context;
static bool g_native_input_context_focused;
static GQuark g_native_input_context_data_quark;
static unsigned int g_input_bridge_sequence;
static long long g_input_result_last_log_ms;
static unsigned int g_input_result_suppressed;
static GFreeFn g_g_free_fn;
static long long g_console_last_log_ms;
static unsigned int g_console_suppressed;
static bool g_browser_dom_probe_pending;
static bool g_browser_use_webkit_default_ua;
static char g_browser_dom_probe_reason[64];
static WPERendererHostCreateClientFn g_wpe_renderer_host_create_client_fn;
static WPERendererBackendEGLCreateFn g_wpe_renderer_backend_egl_create_fn;
static WPERendererBackendEGLDestroyFn g_wpe_renderer_backend_egl_destroy_fn;
static WPERendererBackendEGLGetNativeDisplayFn g_wpe_renderer_backend_egl_get_native_display_fn;
static WPERendererBackendEGLTargetCreateFn g_wpe_renderer_backend_egl_target_create_fn;
static WPERendererBackendEGLTargetDestroyFn g_wpe_renderer_backend_egl_target_destroy_fn;
static WPERendererBackendEGLTargetInitializeFn g_wpe_renderer_backend_egl_target_initialize_fn;
static WPERendererBackendEGLTargetGetNativeWindowFn g_wpe_renderer_backend_egl_target_get_native_window_fn;
static void *g_wpe_renderer_backend;
static void *g_wpe_renderer_target;

typedef struct {
    char preedit_utf8[16];
    bool preedit_enabled;
    bool preedit_started;
} bb10_native_input_context_data_t;

/* Public WebKitInputMethodContextClass layout in WebKit 2.40. The parent type
 * and all functions are still resolved from the packaged WPE DSO at runtime;
 * this compatibility view only supplies the documented virtual methods for
 * our small app-side input method subclass. */
typedef struct {
    GObjectClass parent_class;
    void (*preedit_started)(void *context);
    void (*preedit_changed)(void *context);
    void (*preedit_finished)(void *context);
    void (*committed)(void *context, const char *text);
    gboolean (*delete_surrounding)(void *context, int offset, guint n_chars);
    void (*set_enable_preedit)(void *context, gboolean enabled);
    void (*get_preedit)(void *context, gchar **text, GList **underlines,
            guint *cursor_offset);
    gboolean (*filter_key_event)(void *context, void *key_event);
    void (*notify_focus_in)(void *context);
    void (*notify_focus_out)(void *context);
    void (*notify_cursor_area)(void *context, int x, int y, int width, int height);
    void (*notify_surrounding)(void *context, const char *text, guint length,
            guint cursor_index, guint selection_index);
    void (*reset)(void *context);
    void *reserved[8];
} webkit_input_method_context_class_compat_t;

typedef struct {
    int renderer_fd;
    uint32_t width;
    uint32_t height;
} wpe_html_smoke_state_t;

static wpe_html_smoke_state_t g_wpe_html_smoke = {
    -1,
    0,
    0
};

static long long now_ms(void);
static void app_log(const char *format, ...);
static void pump_glib_main_context(const char *reason, unsigned passes);
static void browser_setup_native_input_context(void);

static void copy_shared_debug_tail_to_path(const char *path)
{
    char buffer[1024];
    const char header[] = "\n--- shared debug tail follows ---\n";
    int in_fd = open(DEBUG_LOG_FILE, O_RDONLY);
    int out_fd = -1;
    off_t end = 0;
    off_t start = 0;
    ssize_t bytes_read = 0;

    if (in_fd < 0) {
        return;
    }

    out_fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0666);
    if (out_fd < 0) {
        close(in_fd);
        return;
    }

    end = lseek(in_fd, 0, SEEK_END);
    if (end > 65536) {
        start = end - 65536;
    }
    if (end >= 0 && lseek(in_fd, start, SEEK_SET) >= 0) {
        write(out_fd, header, sizeof(header) - 1);
        while ((bytes_read = read(in_fd, buffer, sizeof(buffer))) > 0) {
            write(out_fd, buffer, (size_t)bytes_read);
        }
    }

    close(out_fd);
    close(in_fd);
}

static void crash_signal_handler(int signal_number)
{
    char line[] = "APP CRASH_SIGNAL signal=000\n";
    const size_t digit_offset = sizeof("APP CRASH_SIGNAL signal=") - 1;
    unsigned value = signal_number >= 0 ? (unsigned)signal_number : 0;

    if (value > 999) {
        value = 999;
    }
    line[digit_offset] = (char)('0' + ((value / 100) % 10));
    line[digit_offset + 1] = (char)('0' + ((value / 10) % 10));
    line[digit_offset + 2] = (char)('0' + (value % 10));
    if (g_crash_shared_fd >= 0) {
        write(g_crash_shared_fd, line, sizeof(line) - 1);
    }
    if (g_crash_sandbox_fd >= 0) {
        write(g_crash_sandbox_fd, line, sizeof(line) - 1);
    }

    /* b77: only async-signal-safe write calls here. The old handler opened
     * files, formatted timestamps, and copied 64KB tails with lseek/read. */
    _exit(128 + signal_number);
}

static void install_crash_signal_handlers(void)
{
    signal(SIGABRT, crash_signal_handler);
    signal(SIGBUS, crash_signal_handler);
    signal(SIGFPE, crash_signal_handler);
    signal(SIGHUP, crash_signal_handler);
    signal(SIGILL, crash_signal_handler);
    signal(SIGQUIT, crash_signal_handler);
    signal(SIGSEGV, crash_signal_handler);
    signal(SIGTERM, crash_signal_handler);
    signal(SIGTRAP, crash_signal_handler);
}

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

static int copy_file_contents(const char *source_path, const char *dest_path)
{
    char buffer[4096];
    int in_fd;
    int out_fd;
    ssize_t bytes_read;

    in_fd = open(source_path, O_RDONLY);
    if (in_fd < 0) {
        return -1;
    }

    out_fd = open(dest_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (out_fd < 0) {
        int saved_errno = errno;
        close(in_fd);
        errno = saved_errno;
        return -1;
    }

    while ((bytes_read = read(in_fd, buffer, sizeof(buffer))) > 0) {
        ssize_t written = 0;
        while (written < bytes_read) {
            ssize_t rc = write(out_fd, buffer + written, (size_t)(bytes_read - written));
            if (rc < 0) {
                int saved_errno = errno;
                close(out_fd);
                close(in_fd);
                errno = saved_errno;
                return -1;
            }
            written += rc;
        }
    }

    if (bytes_read < 0) {
        int saved_errno = errno;
        close(out_fd);
        close(in_fd);
        errno = saved_errno;
        return -1;
    }

    close(out_fd);
    close(in_fd);
    return 0;
}

static void trim_ascii_text(char *text)
{
    char *start = text;
    char *end;

    if (!text) {
        return;
    }

    while (*start == ' ' || *start == '\t' || *start == '\r' || *start == '\n') {
        start++;
    }

    if (start != text) {
        memmove(text, start, strlen(start) + 1);
    }

    end = text + strlen(text);
    while (end > text && (end[-1] == ' ' || end[-1] == '\t' ||
                end[-1] == '\r' || end[-1] == '\n')) {
        end--;
    }
    *end = '\0';
}

static bool read_text_file_trimmed(const char *path, char *output, size_t output_size)
{
    ssize_t bytes_read;
    int fd;

    if (!path || !output || output_size == 0) {
        return false;
    }

    output[0] = '\0';
    fd = open(path, O_RDONLY);
    if (fd < 0) {
        return false;
    }

    bytes_read = read(fd, output, output_size - 1);
    close(fd);
    if (bytes_read <= 0) {
        output[0] = '\0';
        return false;
    }

    output[bytes_read] = '\0';
    trim_ascii_text(output);
    return output[0] != '\0';
}

static char *read_text_file_allocated(const char *path, size_t max_bytes,
        size_t *length_out)
{
    char *buffer;
    size_t total = 0;
    ssize_t bytes_read;
    int fd;

    if (length_out) {
        *length_out = 0;
    }
    if (!path || max_bytes == 0) {
        return NULL;
    }
    fd = open(path, O_RDONLY);
    if (fd < 0) {
        return NULL;
    }
    buffer = (char *)malloc(max_bytes + 1);
    if (!buffer) {
        close(fd);
        return NULL;
    }
    while (total < max_bytes) {
        bytes_read = read(fd, buffer + total, max_bytes - total);
        if (bytes_read < 0) {
            free(buffer);
            close(fd);
            return NULL;
        }
        if (bytes_read == 0) {
            break;
        }
        total += (size_t)bytes_read;
    }
    close(fd);
    if (total == 0 || total == max_bytes) {
        free(buffer);
        errno = total == max_bytes ? EFBIG : EINVAL;
        return NULL;
    }
    buffer[total] = '\0';
    if (length_out) {
        *length_out = total;
    }
    return buffer;
}

static char *runtime_trim(char *text)
{
    char *end;

    while (*text && isspace((unsigned char)*text))
        text++;
    end = text + strlen(text);
    while (end > text && isspace((unsigned char)end[-1]))
        *--end = '\0';
    return text;
}

static bool runtime_env_key_valid(const char *key)
{
    size_t i;

    if (!key || !key[0])
        return false;
    for (i = 0; key[i]; ++i) {
        unsigned char c = (unsigned char)key[i];
        if (!(c == '_' || (c >= 'A' && c <= 'Z') ||
                    (c >= '0' && c <= '9')))
            return false;
    }
    return true;
}

static void runtime_env_store(runtime_env_entry_t *entries, size_t *count,
        const char *key, const char *value)
{
    size_t i;

    for (i = 0; i < *count; ++i) {
        if (strcmp(entries[i].key, key) == 0) {
            snprintf(entries[i].value, sizeof(entries[i].value), "%s", value);
            return;
        }
    }
    if (*count >= RUNTIME_ENV_MAX_ENTRIES)
        return;
    snprintf(entries[*count].key, sizeof(entries[*count].key), "%s", key);
    snprintf(entries[*count].value, sizeof(entries[*count].value), "%s", value);
    (*count)++;
}

static void runtime_env_parse(char *buffer, runtime_env_entry_t *entries,
        size_t *count)
{
    char *line = buffer;

    while (line && *line) {
        char *next = strchr(line, '\n');
        char *equals;
        char *key;
        char *value;
        size_t length;

        if (next)
            *next++ = '\0';
        key = runtime_trim(line);
        if (!key[0] || key[0] == '#' || key[0] == ';') {
            line = next;
            continue;
        }
        equals = strchr(key, '=');
        if (!equals) {
            line = next;
            continue;
        }
        *equals++ = '\0';
        key = runtime_trim(key);
        value = runtime_trim(equals);
        length = strlen(value);
        if (length >= 2 && ((value[0] == '"' && value[length - 1] == '"') ||
                    (value[0] == '\'' && value[length - 1] == '\''))) {
            value[length - 1] = '\0';
            value++;
        }
        if (runtime_env_key_valid(key) &&
                strlen(key) < RUNTIME_ENV_KEY_BYTES &&
                strlen(value) < RUNTIME_ENV_VALUE_BYTES)
            runtime_env_store(entries, count, key, value);
        line = next;
    }
}

static const char *runtime_env_lookup(const runtime_env_entry_t *entries,
        size_t count, const char *key)
{
    size_t i;

    for (i = 0; i < count; ++i) {
        if (strcmp(entries[i].key, key) == 0)
            return entries[i].value;
    }
    return NULL;
}

static bool runtime_value_is_true(const char *value)
{
    return value && (strcmp(value, "1") == 0 ||
            strcasecmp(value, "on") == 0 ||
            strcasecmp(value, "true") == 0 ||
            strcasecmp(value, "yes") == 0);
}

static void runtime_config_initialize(void)
{
    char *buffer;
    size_t length;
    const char *value;

    if (g_runtime_env_initialized)
        return;
    g_runtime_env_initialized = true;

    buffer = read_text_file_allocated(SANDBOX_RUNTIME_ENV_FILE,
            RUNTIME_ENV_MAX_BYTES, &length);
    if (buffer) {
        runtime_env_parse(buffer, g_runtime_env_sandbox,
                &g_runtime_env_sandbox_count);
        free(buffer);
    }
    buffer = read_text_file_allocated(RUNTIME_ENV_FILE,
            RUNTIME_ENV_MAX_BYTES, &length);
    if (buffer) {
        runtime_env_parse(buffer, g_runtime_env_shared,
                &g_runtime_env_shared_count);
        free(buffer);
    }

    value = runtime_env_lookup(g_runtime_env_shared,
            g_runtime_env_shared_count, "SAFE_MODE");
    if (!value)
        value = runtime_env_lookup(g_runtime_env_sandbox,
                g_runtime_env_sandbox_count, "SAFE_MODE");
    g_runtime_safe_mode = runtime_value_is_true(value);

    value = runtime_env_lookup(g_runtime_env_shared,
            g_runtime_env_shared_count, "PROFILE");
    if (!value)
        value = runtime_env_lookup(g_runtime_env_sandbox,
                g_runtime_env_sandbox_count, "PROFILE");
    if (value && value[0])
        snprintf(g_runtime_profile, sizeof(g_runtime_profile), "%s", value);
}

static bool runtime_key_from_config_path(const char *path, char *key,
        size_t key_size)
{
    const char *base;
    size_t length;
    size_t i;

    if (!path || !path[0] || key_size < 2)
        return false;
    base = strrchr(path, '/');
    base = base ? base + 1 : path;
    length = strlen(base);
    if (length > 4 && strcasecmp(base + length - 4, ".txt") == 0)
        length -= 4;
    if (length == 0 || length >= key_size)
        return false;
    for (i = 0; i < length; ++i) {
        unsigned char c = (unsigned char)base[i];
        if (c == '-')
            key[i] = '_';
        else if (isalnum(c))
            key[i] = (char)toupper(c);
        else
            return false;
    }
    key[length] = '\0';
    return true;
}

static const char *runtime_safe_default(const char *key)
{
    static const struct {
        const char *key;
        const char *value;
    } defaults[] = {
        { "JSC_JIT", "on" },
        { "JSC_REGEXP_JIT", "off" },
        { "JSC_CONCURRENT_JIT", "off" },
        { "JSC_JIT_SCALE", "100" },
        { "MAX_CONNECTIONS_PER_HOST", "6" },
        { "MAX_CONNECTIONS_TOTAL", "17" },
        { "MEMORY_RESOURCE_CACHE_MB", "32" },
        { "PAGE_CACHE", "off" },
        { "UPLOAD_BUDGET", "1048576" },
        { "UPLOAD_BAND_KB", "128" },
        { "TEXTURE_BUDGET_MB", "64" },
        { "MIN_FRAME_MS", "50" },
        { "LOADING_FRAME_MS", "50" },
        { "GPU_FENCE", "4" },
        { "NICOSIA_PAINTING_THREADS", "1" },
        { "NETWORK_TRACE", "off" },
        { "WEBKIT_IPC_TRACE", "off" },
        { "PERFORMANCE_PROBE", "off" }
    };
    size_t i;

    for (i = 0; i < sizeof(defaults) / sizeof(defaults[0]); ++i) {
        if (strcmp(defaults[i].key, key) == 0)
            return defaults[i].value;
    }
    return NULL;
}

static bool read_config_text(const char *shared_path,
        const char *sandbox_path,
        char *output,
        size_t output_size,
        const char **source_path)
{
    int shared_errno;
    char runtime_key[RUNTIME_ENV_KEY_BYTES];
    const char *runtime_value = NULL;
    const char *safe_value = NULL;

    if (source_path) {
        *source_path = NULL;
    }
    runtime_key[0] = '\0';

    runtime_config_initialize();
    if (runtime_key_from_config_path(shared_path, runtime_key,
                sizeof(runtime_key))) {
        if (g_runtime_safe_mode)
            safe_value = runtime_safe_default(runtime_key);
        if (safe_value) {
            snprintf(output, output_size, "%s", safe_value);
            if (source_path)
                *source_path = "builtin:safe-v1";
            return true;
        }
        runtime_value = runtime_env_lookup(g_runtime_env_shared,
                g_runtime_env_shared_count, runtime_key);
        if (runtime_value) {
            snprintf(output, output_size, "%s", runtime_value);
            if (source_path)
                *source_path = RUNTIME_ENV_FILE;
            return true;
        }
    }

    if (read_text_file_trimmed(shared_path, output, output_size)) {
        if (source_path) {
            *source_path = shared_path;
        }
        return true;
    }

    shared_errno = errno;
    if (runtime_key[0]) {
        runtime_value = runtime_env_lookup(g_runtime_env_sandbox,
                g_runtime_env_sandbox_count, runtime_key);
        if (runtime_value) {
            snprintf(output, output_size, "%s", runtime_value);
            if (source_path)
                *source_path = SANDBOX_RUNTIME_ENV_FILE;
            return true;
        }
    }
    if (read_text_file_trimmed(sandbox_path, output, output_size)) {
        if (source_path) {
            *source_path = sandbox_path;
        }
        return true;
    }

    errno = shared_errno;
    return false;
}

/* b80: frame pacing is cross-process control traffic, not durable user data.
 * Keep it in QNX shared RAM so WebProcess polling never reaches devb-sdmmc. */
static bool write_wpe_pacing_file(int target_ms, const char *reason)
{
    FILE *file;

    if (!g_wpe_pacing_file[0]) {
        app_log("GATE9_PACING_RAM_WRITE_FAIL reason=%s target_ms=%d error=path-unset",
                reason ? reason : "unknown", target_ms);
        return false;
    }

    file = fopen(g_wpe_pacing_file, "w");
    if (!file) {
        app_log("GATE9_PACING_RAM_WRITE_FAIL reason=%s target_ms=%d path=%s errno=%d %s",
                reason ? reason : "unknown", target_ms, g_wpe_pacing_file,
                errno, strerror(errno));
        return false;
    }
    fprintf(file, "%d\n", target_ms);
    fclose(file);
    app_log("GATE9_PACING_RAM_WRITE reason=%s target_ms=%d path=%s",
            reason ? reason : "unknown", target_ms, g_wpe_pacing_file);
    return true;
}

static void log_line(FILE *file, const char *tag, const char *format, va_list args)
{
    if (!file) {
        return;
    }

    fprintf(file, "[%lld] %s ", now_ms(), tag);
    vfprintf(file, format, args);
    fputc('\n', file);
    if (file == g_debug_log) {
        g_debug_log_dirty = true;
    } else if (file == g_touch_log) {
        g_touch_log_dirty = true;
    }
    /* b77: never fsync per log line. The b76 death produced 2,516 io-blk
     * lseek errors from the browser PID, drove devb-sdmmc to 32.73% CPU,
     * then trapped the kernel in vm_pageio. Full buffering plus a five-second
     * fflush ceiling keeps evidence without forcing each diagnostic line
     * through the flash/page-I/O path. */
}

static void flush_runtime_logs_if_due(bool force)
{
    long long now = now_ms();

    if (!force && g_runtime_log_last_flush_ms > 0 &&
            now - g_runtime_log_last_flush_ms < RUNTIME_LOG_FLUSH_INTERVAL_MS) {
        return;
    }
    if (g_debug_log && g_debug_log_dirty) {
        fflush(g_debug_log);
        g_debug_log_dirty = false;
    }
    if (g_touch_log && g_touch_log_dirty) {
        fflush(g_touch_log);
        g_touch_log_dirty = false;
    }
    g_runtime_log_last_flush_ms = now;
}

/* On QNX, stat("/proc") reports system free memory in st_size. */
static long long device_free_memory_mb(void)
{
    struct stat st;

    if (stat("/proc", &st) != 0) {
        return -1;
    }

    return (long long)st.st_size / (1024LL * 1024LL);
}

static void app_log(const char *format, ...)
{
    va_list args;
    va_list shared_args;
    va_list stderr_args;

    va_start(args, format);
    va_copy(shared_args, args);
    va_copy(stderr_args, args);
    /* b77: the shared file is the one canonical runtime log. The previous
     * sandbox mirror doubled all flash writes; crash handling still copies
     * a fixed signal record into the sandbox only when it is needed. */
    log_line(g_debug_log, "APP", format, shared_args);
    if (!g_debug_log) {
        fprintf(stderr, "APP: ");
        vfprintf(stderr, format, stderr_args);
        fputc('\n', stderr);
    }
    va_end(stderr_args);
    va_end(shared_args);
    va_end(args);
}

static void touch_log(const char *format, ...)
{
    va_list args;
    va_start(args, format);
    log_line(g_touch_log, "TOUCH", format, args);
    va_end(args);
}

static void reset_wpe_child_logs(void)
{
    /* b78: child logs may live in g_child_log_dir (default /dev/shmem) or,
     * historically, on flash - clean both so stale sessions never confuse
     * the poisoned/storm detectors. */
    static const char *const names[] = {
        "wpe-child-0-9.stdout.log",
        "wpe-child-0-9.stderr.log",
        "wpe-child-1-12.stdout.log",
        "wpe-child-1-12.stderr.log",
        NULL
    };
    const char *const *name;
    char path[256];

    for (name = names; *name; ++name) {
        snprintf(path, sizeof(path), "%s/%s", g_child_log_dir, *name);
        if (unlink(path) == 0) {
            app_log("wpe child log reset path=%s", path);
        }
        snprintf(path, sizeof(path), SANDBOX_LOG_DIR "/%s", *name);
        if (unlink(path) == 0) {
            app_log("wpe child log reset path=%s", path);
        }
    }
}

static void open_app_logs(void)
{
    char cwd[512];
    const char *home = getenv("HOME");
    FILE *sandbox_marker = NULL;
    bool shared_log_opened = false;
    int shared_log_errno = 0;

    mkdir_if_needed("/accounts/1000/shared/misc");
    if (mkdir_if_needed(LOG_DIR) != 0) {
        fprintf(stderr, "APP: failed to create log dir %s: %s\n", LOG_DIR, strerror(errno));
    }
    mkdir_if_needed("data");
    mkdir_if_needed(SANDBOX_LOG_DIR);

    g_debug_log = fopen(DEBUG_LOG_FILE, "a");
    if (!g_debug_log) {
        shared_log_errno = errno;
        fprintf(stderr, "APP: failed to open %s: %s\n", DEBUG_LOG_FILE, strerror(errno));
    } else {
        shared_log_opened = true;
        g_runtime_debug_log_path = DEBUG_LOG_FILE;
    }

    /* b80: a root-created shared folder once had mode 2755 on Q5, so the
     * app silently lost its only persistent runtime log. Keep exactly one
     * buffered flash log, but fall back to appdata when shared creation is
     * denied. Never truncate the fallback with the normal marker file. */
    if (!g_debug_log) {
        g_debug_log = fopen(SANDBOX_DEBUG_LOG_FILE, "a");
        if (!g_debug_log) {
            fprintf(stderr, "APP: failed to open fallback %s: %s\n",
                    SANDBOX_DEBUG_LOG_FILE, strerror(errno));
        } else {
            g_runtime_debug_log_path = SANDBOX_DEBUG_LOG_FILE;
            fprintf(stderr, "APP: using sandbox runtime log fallback %s\n",
                    SANDBOX_DEBUG_LOG_FILE);
        }
    }
    if (g_debug_log) {
        setvbuf(g_debug_log, g_debug_log_buffer, _IOFBF,
                sizeof(g_debug_log_buffer));
    }
    g_crash_shared_fd = open(DEBUG_LOG_FILE,
            O_WRONLY | O_CREAT | O_APPEND, 0666);

    if (shared_log_opened) {
        sandbox_marker = fopen(SANDBOX_DEBUG_LOG_FILE, "w");
        if (sandbox_marker) {
            fputs("b80 runtime log: /accounts/1000/shared/misc/BB10browser/debug.log\n",
                    sandbox_marker);
            fclose(sandbox_marker);
        } else {
            fprintf(stderr, "APP: failed to write %s marker: %s\n",
                    SANDBOX_DEBUG_LOG_FILE, strerror(errno));
        }
    }
    g_crash_sandbox_fd = open(SANDBOX_DEBUG_LOG_FILE,
            O_WRONLY | O_CREAT | O_APPEND, 0666);

    g_touch_log = fopen(TOUCH_LOG_FILE, "a");
    if (!g_touch_log) {
        fprintf(stderr, "APP: failed to open %s: %s\n", TOUCH_LOG_FILE, strerror(errno));
    } else {
        setvbuf(g_touch_log, g_touch_log_buffer, _IOFBF,
                sizeof(g_touch_log_buffer));
    }

    if (!getcwd(cwd, sizeof(cwd))) {
        snprintf(cwd, sizeof(cwd), "unknown:%s", strerror(errno));
    }
    app_log("log opened app=%s version=%s runtime_log=%s shared_dir=%s shared_errno=%d sandbox_log=%s cwd_log=%s cwd=%s home=%s",
            APP_NAME, APP_VERSION,
            g_runtime_debug_log_path ? g_runtime_debug_log_path : "none",
            LOG_DIR, shared_log_errno, SANDBOX_DEBUG_LOG_FILE,
            CWD_DEBUG_LOG_FILE, cwd, home ? home : "unset");
}

static void log_path_probe(const char *label, const char *path)
{
    struct stat st;
    int stat_rc;
    int stat_errno;
    int access_rc;
    int access_errno;

    errno = 0;
    memset(&st, 0, sizeof(st));
    stat_rc = stat(path, &st);
    stat_errno = errno;

    errno = 0;
    access_rc = access(path, X_OK);
    access_errno = errno;

    app_log("path probe %s path=%s stat=%d errno=%d mode=%lo size=%lld access_x=%d errno=%d",
            label,
            path,
            stat_rc,
            stat_errno,
            (unsigned long)st.st_mode,
            (long long)st.st_size,
            access_rc,
            access_errno);
}

static unsigned int byte_checksum(const unsigned char *buffer, size_t size)
{
    unsigned int checksum = 0;
    size_t i;

    for (i = 0; i < size; ++i) {
        checksum = (checksum * 33u) ^ buffer[i];
    }

    return checksum;
}

static void probe_random_device_path(const char *path)
{
    unsigned char buffer[32];
    int fd;
    ssize_t bytes_read;
    int saved_errno;

    log_path_probe(path, path);

    memset(buffer, 0, sizeof(buffer));
    errno = 0;
    fd = open(path, O_RDONLY | O_NONBLOCK);
    saved_errno = errno;
    if (fd < 0) {
        app_log("rng probe open path=%s fd=%d errno=%d", path, fd, saved_errno);
        return;
    }

    errno = 0;
    bytes_read = read(fd, buffer, sizeof(buffer));
    saved_errno = errno;
    app_log("rng probe read path=%s fd=%d rc=%d errno=%d checksum=%08x",
            path,
            fd,
            (int)bytes_read,
            saved_errno,
            bytes_read > 0 ? byte_checksum(buffer, (size_t)bytes_read) : 0u);
    close(fd);
}

static void probe_random_api(void)
{
    unsigned char buffer[32];
    GetEntropyFn getentropy_fn;
    GetRandomFn getrandom_fn;
    Arc4RandomBufFn arc4random_buf_fn;
    int rc;
    int saved_errno;

    app_log("rng probe start");
    probe_random_device_path("/dev/urandom");
    probe_random_device_path("/dev/random");
    probe_random_device_path("/dev/srandom");

    memset(buffer, 0, sizeof(buffer));
    getentropy_fn = (GetEntropyFn)dlsym(RTLD_DEFAULT, "getentropy");
    if (getentropy_fn) {
        errno = 0;
        rc = getentropy_fn(buffer, sizeof(buffer));
        saved_errno = errno;
        app_log("rng probe getentropy symbol=%p rc=%d errno=%d checksum=%08x",
                (void *)getentropy_fn,
                rc,
                saved_errno,
                rc == 0 ? byte_checksum(buffer, sizeof(buffer)) : 0u);
    } else {
        app_log("rng probe getentropy symbol missing");
    }

    memset(buffer, 0, sizeof(buffer));
    getrandom_fn = (GetRandomFn)dlsym(RTLD_DEFAULT, "getrandom");
    if (getrandom_fn) {
        errno = 0;
        rc = (int)getrandom_fn(buffer, sizeof(buffer), 0);
        saved_errno = errno;
        app_log("rng probe getrandom symbol=%p rc=%d errno=%d checksum=%08x",
                (void *)getrandom_fn,
                rc,
                saved_errno,
                rc > 0 ? byte_checksum(buffer, (size_t)rc) : 0u);
    } else {
        app_log("rng probe getrandom symbol missing");
    }

    memset(buffer, 0, sizeof(buffer));
    arc4random_buf_fn = (Arc4RandomBufFn)dlsym(RTLD_DEFAULT, "arc4random_buf");
    if (arc4random_buf_fn) {
        arc4random_buf_fn(buffer, sizeof(buffer));
        app_log("rng probe arc4random_buf symbol=%p checksum=%08x",
                (void *)arc4random_buf_fn,
                byte_checksum(buffer, sizeof(buffer)));
    } else {
        app_log("rng probe arc4random_buf symbol missing");
    }
    app_log("rng probe end");
}

static void ensure_runtime_symlink(const char *link_path, const char *target_path)
{
    int rc;
    int saved_errno;

    errno = 0;
    rc = unlink(link_path);
    saved_errno = errno;
    if (rc != 0 && saved_errno == EISDIR) {
        errno = 0;
        rc = rmdir(link_path);
        saved_errno = errno;
    }

    errno = 0;
    rc = symlink(target_path, link_path);
    saved_errno = errno;
    if (rc == 0 || saved_errno == EEXIST) {
        app_log("runtime symlink link=%s target=%s rc=%d errno=%d", link_path, target_path, rc, saved_errno);
    } else {
        app_log("runtime symlink failed link=%s target=%s rc=%d errno=%d", link_path, target_path, rc, saved_errno);
    }
    log_path_probe(link_path, link_path);
}

static const char *package_name_from_home(const char *home)
{
    static char package_name[256];
    const char *slash;
    size_t length;

    if (!home || !home[0]) {
        return NULL;
    }

    length = strlen(home);
    if (length > 5 && strcmp(home + length - 5, "/data") == 0) {
        const char *end = home + length - 5;
        const char *start = end;

        while (start > home && start[-1] != '/') {
            start--;
        }

        if (end > start) {
            size_t package_length = (size_t)(end - start);
            if (package_length >= sizeof(package_name)) {
                package_length = sizeof(package_name) - 1;
            }
            memcpy(package_name, start, package_length);
            package_name[package_length] = '\0';
            return package_name;
        }
    }

    slash = strrchr(home, '/');
    if (!slash || !slash[1]) {
        return home;
    }

    return slash + 1;
}

/* b46: render at 1/N resolution and let screen upscale the webview window.
 * Full-resolution tile churn poisons the 2012 GL driver minutes after a
 * heavy page settles (upload-fail storm -> reset); quarter pixel volume is
 * the mitigation proven on this hardware. render-downscale.txt overrides. */
/* b56: percent render zoom — 100 native, 150 = 1.5x bigger UI, 200 = 2x.
 * The page renders smaller and screen upscales the webview: bigger elements
 * and less GPU pixel load in one knob. render-downscale.txt accepts a legacy
 * factor (1-4) or a percent (100-400). */
/* b88: native-resolution profile. The 720x720 panel reserves 80px for the
 * native toolbar, leaving a pixel-exact 720x640 WebKit surface. */
static int g_render_scale_pct = 100;
static float g_device_scale_factor = 1.0f;
/* One worker uses the second Krait core without Berry's fully serialized
 * painting or an unbounded automatic thread count. */
static int g_nicosia_painting_threads = 1;
/* b62: DOM probe/dump is debug-only now; off unless dom-probe.txt=on. */
static bool g_browser_dom_debug_enabled = false;
/* b76: production startup skips the standalone diagnostics that duplicate
 * work done by the real WebView. startup-smoke.txt=on restores them. */
static bool g_startup_smoke_enabled = false;
/* b74: zoom applied at gate5, kept for forced-repaint nudges. */
static int g_browser_zoom_pct = 100;
/* b93: Term49-compatible Shift+Space two-beolsik input and persistent A/한
 * toolbar status. The feature is app-side and can be disabled without touching
 * WPE using hangul-input.txt=off. */
static bool g_hangul_input_feature_enabled = true;
static bool g_keyboard_shift_active;
static bool g_keyboard_alt_active;
static char g_browser_language[16] = "ko-KR";
static char g_browser_language_env[64] = "ko_KR:ko:en_US:en";
/* b93: document-start touch feedback is on by default and can be disabled for
 * compatibility tests with touch-highlight.txt=off. */
static bool g_touch_highlight_enabled = true;
/* b116: pinch zoom crops/scales the already-rendered Screen buffer. It never
 * changes WebKit page zoom while the fingers move. pinch-zoom.txt=off is the
 * rollback. */
static bool g_pinch_zoom_enabled = true;
/* b82: keep the persistent website data manager (cookies/localStorage), but
 * default the remote-resource cache to DOCUMENT_VIEWER. This prevents the
 * ~55MB WebKitCache population from overlapping WPE code paging and Screen
 * work in the vm_pageio@301 reset window. cache-model.txt=1 restores the old
 * WEB_BROWSER policy without rebuilding; 2 selects PRIMARY_WEB_BROWSER. */
static int g_browser_cache_model = 0;
static const char *g_browser_cache_model_source = "default";
static bool g_browser_dns_prefetch_done = false;
static bool browser_text_is_true(const char *text);
static void browser_force_repaint(const char *reason);
static void browser_reset_screen_magnifier(app_state_t *state, const char *reason);

#define NETTLE_BENCHMARK_BLOCK_BYTES (1024u * 1024u)
#define NETTLE_BENCHMARK_ROUNDS 64u
#define NETTLE_BENCHMARK_AES128_KEY_BYTES 16u
#define NETTLE_BENCHMARK_SHA256_DIGEST_BYTES 32u

typedef union {
    uint64_t alignment;
    unsigned char bytes[512];
} NettleBenchmarkContext;

typedef void (*NettleAes128SetEncryptKeyFn)(void *context,
        const unsigned char *key);
typedef void (*NettleAes128EncryptFn)(const void *context, size_t length,
        unsigned char *destination, const unsigned char *source);
typedef void (*NettleSha256InitFn)(void *context);
typedef void (*NettleSha256UpdateFn)(void *context, size_t length,
        const unsigned char *data);
typedef void (*NettleSha256DigestFn)(void *context, size_t length,
        unsigned char *digest);

static double nettle_benchmark_elapsed_seconds(const struct timespec *start,
        const struct timespec *end)
{
    return (double)(end->tv_sec - start->tv_sec) +
        (double)(end->tv_nsec - start->tv_nsec) / 1000000000.0;
}

/* b90: BB10 rejects ELF files copied onto writable storage even for root.
 * Run the Nettle microbenchmark inside the signed app instead. The selected
 * dispatch path is process-global after the first crypto call, so compare
 * legacy and armv7-neon in separate launches. The normal default is off. */
static bool run_nettle_benchmark_if_requested(void)
{
    static const unsigned char key[NETTLE_BENCHMARK_AES128_KEY_BYTES] = {
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
        0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f
    };
    char enabled_buf[24];
    const char *source_path = NULL;
    const char *override = getenv("NETTLE_FAT_OVERRIDE");
    const char *profile = override ? "armv7-neon" : "legacy";
    const char *dynamic_error;
    void *nettle_handle;
    NettleAes128SetEncryptKeyFn aes128_set_encrypt_key_fn;
    NettleAes128EncryptFn aes128_encrypt_fn;
    NettleSha256InitFn sha256_init_fn;
    NettleSha256UpdateFn sha256_update_fn;
    NettleSha256DigestFn sha256_digest_fn;
    unsigned char *source;
    unsigned char *destination;
    NettleBenchmarkContext aes;
    NettleBenchmarkContext sha;
    unsigned char digest[NETTLE_BENCHMARK_SHA256_DIGEST_BYTES];
    struct timespec start;
    struct timespec end;
    double seconds;
    unsigned int round;
    const unsigned int total_bytes =
        NETTLE_BENCHMARK_BLOCK_BYTES * NETTLE_BENCHMARK_ROUNDS;

    if (!read_config_text(LOG_DIR "/nettle-benchmark.txt",
                "data/nettle-benchmark.txt", enabled_buf,
                sizeof(enabled_buf), &source_path) ||
            !browser_text_is_true(enabled_buf)) {
        app_log("GATE0_NETTLE_BENCH enabled=0 source=%s",
                source_path ? source_path : "default-off");
        return false;
    }

    nettle_handle = dlopen("libnettle.so.8", RTLD_NOW | RTLD_LOCAL);
    if (!nettle_handle) {
        dynamic_error = dlerror();
        app_log("GATE0_NETTLE_BENCH_FAIL reason=dlopen error=%s",
                dynamic_error ? dynamic_error : "unknown");
        flush_runtime_logs_if_due(true);
        return false;
    }
    dlerror();
    aes128_set_encrypt_key_fn = (NettleAes128SetEncryptKeyFn)
        dlsym(nettle_handle, "nettle_aes128_set_encrypt_key");
    aes128_encrypt_fn = (NettleAes128EncryptFn)
        dlsym(nettle_handle, "nettle_aes128_encrypt");
    sha256_init_fn = (NettleSha256InitFn)
        dlsym(nettle_handle, "nettle_sha256_init");
    sha256_update_fn = (NettleSha256UpdateFn)
        dlsym(nettle_handle, "nettle_sha256_update");
    sha256_digest_fn = (NettleSha256DigestFn)
        dlsym(nettle_handle, "nettle_sha256_digest");
    dynamic_error = dlerror();
    if (!aes128_set_encrypt_key_fn || !aes128_encrypt_fn ||
            !sha256_init_fn || !sha256_update_fn || !sha256_digest_fn) {
        app_log("GATE0_NETTLE_BENCH_FAIL reason=dlsym error=%s",
                dynamic_error ? dynamic_error : "missing-symbol");
        dlclose(nettle_handle);
        flush_runtime_logs_if_due(true);
        return false;
    }

    source = malloc(NETTLE_BENCHMARK_BLOCK_BYTES);
    destination = malloc(NETTLE_BENCHMARK_BLOCK_BYTES);
    if (!source || !destination) {
        app_log("GATE0_NETTLE_BENCH_FAIL reason=malloc source=%p destination=%p",
                (void *)source, (void *)destination);
        free(source);
        free(destination);
        dlclose(nettle_handle);
        flush_runtime_logs_if_due(true);
        return false;
    }

    memset(source, 0x5a, NETTLE_BENCHMARK_BLOCK_BYTES);
    memset(&aes, 0, sizeof(aes));
    memset(&sha, 0, sizeof(sha));
    app_log("GATE0_NETTLE_BENCH_BEGIN profile=%s override=%s bytes=%u source=%s",
            profile, override ? override : "none", total_bytes,
            source_path ? source_path : "?");

    aes128_set_encrypt_key_fn(aes.bytes, key);
    clock_gettime(CLOCK_MONOTONIC, &start);
    for (round = 0; round < NETTLE_BENCHMARK_ROUNDS; ++round)
        aes128_encrypt_fn(aes.bytes, NETTLE_BENCHMARK_BLOCK_BYTES,
                destination, source);
    clock_gettime(CLOCK_MONOTONIC, &end);
    seconds = nettle_benchmark_elapsed_seconds(&start, &end);
    app_log("GATE0_NETTLE_BENCH_AES128 profile=%s mbps=%.2f bytes=%u seconds=%.6f",
            profile, seconds > 0.0 ? 64.0 / seconds : 0.0,
            total_bytes, seconds);

    clock_gettime(CLOCK_MONOTONIC, &start);
    for (round = 0; round < NETTLE_BENCHMARK_ROUNDS; ++round) {
        sha256_init_fn(sha.bytes);
        sha256_update_fn(sha.bytes, NETTLE_BENCHMARK_BLOCK_BYTES, source);
        sha256_digest_fn(sha.bytes, sizeof(digest), digest);
    }
    clock_gettime(CLOCK_MONOTONIC, &end);
    seconds = nettle_benchmark_elapsed_seconds(&start, &end);
    app_log("GATE0_NETTLE_BENCH_SHA256 profile=%s mbps=%.2f bytes=%u seconds=%.6f digest0=%02x",
            profile, seconds > 0.0 ? 64.0 / seconds : 0.0,
            total_bytes, seconds, digest[0]);

    free(source);
    free(destination);
    dlclose(nettle_handle);
    app_log("GATE0_NETTLE_BENCH_DONE profile=%s", profile);
    flush_runtime_logs_if_due(true);
    return true;
}

static void browser_prefetch_configured_dns(void)
{
    static const char *const naver_hosts[] = {
        "m.naver.com",
        "www.naver.com",
        "ssl.pstatic.net",
        "mm.pstatic.net",
        "apollo-cdn.pstatic.net",
        "editor-static.pstatic.net",
        "mblogthumb-phinf.pstatic.net"
    };
    char mode[24];
    const char *source = NULL;
    size_t i;

    if (g_browser_dns_prefetch_done)
        return;
    g_browser_dns_prefetch_done = true;

    if (!read_config_text(LOG_DIR "/dns-prefetch.txt", "data/dns-prefetch.txt",
                mode, sizeof(mode), &source) ||
            strcasecmp(mode, "off") == 0 || mode[0] == '0') {
        app_log("GATE5_DNS_PREFETCH enabled=0 source=%s",
                source ? source : "default-off");
        return;
    }
    if (strcasecmp(mode, "naver") != 0 && !browser_text_is_true(mode)) {
        app_log("GATE5_DNS_PREFETCH_INVALID raw=%s source=%s fallback=off",
                mode, source ? source : "?");
        return;
    }
    if (!g_webkit_web_context_prefetch_dns_fn &&
            (!g_webkit_network_session || !g_webkit_network_session_prefetch_dns_fn)) {
        app_log("GATE5_DNS_PREFETCH_UNAVAILABLE context=%p context_symbol=%p session=%p session_symbol=%p",
                g_webkit_context, (void *)g_webkit_web_context_prefetch_dns_fn,
                g_webkit_network_session,
                (void *)g_webkit_network_session_prefetch_dns_fn);
        return;
    }

    for (i = 0; i < sizeof(naver_hosts) / sizeof(naver_hosts[0]); ++i) {
        if (g_webkit_network_session && g_webkit_network_session_prefetch_dns_fn)
            g_webkit_network_session_prefetch_dns_fn(
                    g_webkit_network_session, naver_hosts[i]);
        else
            g_webkit_web_context_prefetch_dns_fn(g_webkit_context, naver_hosts[i]);
    }
    app_log("GATE5_DNS_PREFETCH enabled=1 api=%s profile=naver hosts=%u source=%s",
            g_webkit_network_session && g_webkit_network_session_prefetch_dns_fn ?
            "network-session" : "web-context",
            (unsigned)(sizeof(naver_hosts) / sizeof(naver_hosts[0])),
            source ? source : "default");
}

static void browser_configure_language_and_cookies(void)
{
    const char *ko_languages[] = { "ko-KR", "ko", "en-US", "en", NULL };
    const char *en_languages[] = { "en-US", "en", NULL };
    const char *const *languages = strcasecmp(g_browser_language, "en-US") == 0 ?
        en_languages : ko_languages;
    const char *home = getenv("HOME");
    char cookie_path[768];
    void *cookie_manager = NULL;

    if (g_webkit_context && g_webkit_web_context_set_preferred_languages_fn) {
        g_webkit_web_context_set_preferred_languages_fn(g_webkit_context, languages);
        app_log("GATE5_PREFERRED_LANGUAGES api=web-context primary=%s accept=%s",
                g_browser_language,
                strcasecmp(g_browser_language, "en-US") == 0 ?
                "en-US,en" : "ko-KR,ko,en-US,en");
    } else {
        app_log("GATE5_PREFERRED_LANGUAGES unavailable context=%p symbol=%p",
                g_webkit_context,
                (void *)g_webkit_web_context_set_preferred_languages_fn);
    }

    if (g_webkit_network_session_get_default_fn)
        g_webkit_network_session = g_webkit_network_session_get_default_fn();
    if (g_webkit_network_session && g_webkit_network_session_get_cookie_manager_fn)
        cookie_manager = g_webkit_network_session_get_cookie_manager_fn(
                g_webkit_network_session);

    if (cookie_manager && g_webkit_cookie_manager_set_persistent_storage_fn &&
            home && home[0]) {
        snprintf(cookie_path, sizeof(cookie_path), "%s/data/cookies.sqlite", home);
        /* WebKitCookiePersistentStorage: TEXT=0, SQLITE=1. */
        g_webkit_cookie_manager_set_persistent_storage_fn(
                cookie_manager, cookie_path, 1);
        app_log("GATE5_COOKIE_STORAGE api=network-session type=sqlite path=%s session=%p manager=%p",
                cookie_path, g_webkit_network_session, cookie_manager);
    } else {
        app_log("GATE5_COOKIE_STORAGE unavailable session=%p manager=%p setter=%p home=%s",
                g_webkit_network_session, cookie_manager,
                (void *)g_webkit_cookie_manager_set_persistent_storage_fn,
                home ? home : "(null)");
    }
}

static const char *browser_cache_model_name(int model)
{
    switch (model) {
    case 1:
        return "web-browser";
    case 2:
        return "primary-web-browser";
    default:
        return "document-viewer";
    }
}

static int browser_configured_cache_model(void)
{
    char buf[32];
    const char *source = NULL;
    int model = 0;

    if (read_config_text(LOG_DIR "/cache-model.txt", "data/cache-model.txt",
                buf, sizeof(buf), &source)) {
        char *end = NULL;
        long parsed = strtol(buf, &end, 10);

        if (end != buf && *end == '\0' && parsed >= 0 && parsed <= 2) {
            model = (int)parsed;
        } else if (strcasecmp(buf, "document-viewer") == 0) {
            model = 0;
        } else if (strcasecmp(buf, "web-browser") == 0) {
            model = 1;
        } else if (strcasecmp(buf, "primary-web-browser") == 0) {
            model = 2;
        } else {
            app_log("GATE6_CACHE_MODEL_CONFIG_INVALID source=%s raw=%s fallback=0",
                    source ? source : "?", buf);
        }
    }

    g_browser_cache_model = model;
    g_browser_cache_model_source = source ? source : "default";
    return model;
}

/* b79/b81: pre-fault the runtime binaries. The b61-era "quiet deaths" decode
 * to a kernel bug: vm_pageio@301 panics inside devb-sdmmc while demand-
 * paging file-backed code pages (kring shows WPEWebProcess as the running
 * thread; two post-b78 deaths confirm neither app-side writes nor child-log
 * writes were the trigger). The 62MB libWPEWebKit is paged in 4KB at a time
 * as hydration first-touches cold code, so loads run a page-in storm right
 * through the buggy path. Reading every heavy binary once at startup moves
 * that storm to one calm, sequential pass; with ~1GB free the cache keeps
 * the pages and steady-state faults drop to ~zero. prefault-libs.txt=off
 * disables. b81 targets the canonical .so.3 runtime file: the bundle used to
 * contain three physical copies, while b79 warmed .so.3.20.7 and the loader
 * mapped a different inode named .so.3. */
static void browser_prefault_runtime(void)
{
    static const char *const relative_paths[] = {
        "lib/libWPEWebKit-2.0.so.1",
        /* Standalone JSC is a diagnostics-only runtime. Production WPE has
         * JSC in libWPEWebKit and never runs the startup smoke, so warming
         * the extra 10.6MB DSO only delays the first visible frame. */
        "lib/libicudata.so.66.1",
        "lib/libicui18n.so.66.1",
        "lib/libicuuc.so.66.1",
        "lib/libcairo.so.2",
        "lib/libpixman-1.so.42",
        "lib/libjpeg.so.8",
        "lib/libglib-2.0.so.0",
        "lib/libsoup-3.0.so.0",
        "lib/libnghttp2.so.38",
        "lib/libepoxy.so.0",
        "libexec/wpe-webkit-2.0/WPEWebProcess.bin",
        "libexec/wpe-webkit-2.0/WPENetworkProcess.bin",
        NULL
    };
    char cfg[16];
    const char *cfg_src = NULL;
    char path[512];
    static char buffer[262144];
    const char *const *rel;
    long long started_ms;
    long long total_bytes = 0;
    int files = 0;

    if (read_config_text(LOG_DIR "/prefault-libs.txt", "data/prefault-libs.txt",
                cfg, sizeof(cfg), &cfg_src) &&
            (strcasecmp(cfg, "off") == 0 || cfg[0] == '0')) {
        app_log("GATE0_PREFAULT skipped source=%s", cfg_src ? cfg_src : "?");
        return;
    }
    {
        const char *home = getenv("HOME");
        const char *package_name = home ? package_name_from_home(home) : NULL;

        if (!package_name || !package_name[0]) {
            app_log("GATE0_PREFAULT skipped: HOME unset");
            return;
        }

    started_ms = now_ms();
    for (rel = relative_paths; *rel; ++rel) {
        int fd;
        ssize_t got;
        long long file_bytes = 0;

        snprintf(path, sizeof(path), "/apps/%s/native/%s", package_name, *rel);
        fd = open(path, O_RDONLY);
        if (fd < 0) {
            continue;
        }
        while ((got = read(fd, buffer, sizeof(buffer))) > 0) {
            file_bytes += got;
        }
        close(fd);
        total_bytes += file_bytes;
        files++;
    }
    }
    app_log("GATE0_PREFAULT files=%d mb=%lld ms=%lld webkit=libWPEWebKit-2.0.so.1",
            files, total_bytes >> 20, now_ms() - started_ms);
}

static void configure_wpe_child_environment(void)
{
    const char *home = getenv("HOME");
    const char *package_name = package_name_from_home(home);
    const char *old_library_path = getenv("LD_LIBRARY_PATH");
    char native_dir[512];
    char lib_dir[640];
    char exec_dir[640];
    char web_process[768];
    char network_process[768];
    char library_path[1200];
    char gio_modules_dir[768];
    char ca_cert_file[768];
    char shared_ca_cert_file[768];
    char wpe_lib_runtime_dir[768];
    char wpe_libexec_runtime_dir[768];
    char injected_bundle[900];
    char dbus_session_address[900];
    char dbus_system_address[900];
    char xdg_cache_home[768];
    char fontconfig_cache_dir[900];
    char wpe_window_group[64];
    char wpe_web_x[16];
    char wpe_web_y[16];
    char wpe_web_width[16];
    char wpe_web_height[16];
    const char *active_locale;
    int tmp_mkdir_rc;
    int tmp_mkdir_errno;

    if (!package_name) {
        app_log("wpe env skipped: HOME unset");
        return;
    }

    /* b95: QNX exposes no usable locale catalogue on these devices, so
     * LANG=ko_KR.UTF-8 alone falls back to the C locale. LANGUAGE still feeds
     * GLib/WebKit's preferred-language path and is safe to pass to every
     * child; the document-start companion below covers navigator.language. */
    {
        char language_buf[32];
        const char *language_source = NULL;

        if (read_config_text(LANGUAGE_FILE, SANDBOX_LANGUAGE_FILE,
                    language_buf, sizeof(language_buf), &language_source)) {
            if (strcasecmp(language_buf, "en") == 0 ||
                    strcasecmp(language_buf, "en-US") == 0 ||
                    strcasecmp(language_buf, "en_US") == 0) {
                snprintf(g_browser_language, sizeof(g_browser_language), "en-US");
                snprintf(g_browser_language_env, sizeof(g_browser_language_env),
                        "en_US:en");
            } else if (strcasecmp(language_buf, "ko") != 0 &&
                    strcasecmp(language_buf, "ko-KR") != 0 &&
                    strcasecmp(language_buf, "ko_KR") != 0) {
                app_log("GATE5_LANGUAGE_INVALID raw=%s fallback=ko-KR",
                        language_buf);
            }
        }
        setenv("LANGUAGE", g_browser_language_env, 1);
        app_log("GATE5_LANGUAGE_CONFIG requested=%s language_env=%s source=%s",
                g_browser_language, g_browser_language_env,
                language_source ? language_source : "default-ko-KR");
    }

    {
        char poll_buf[16];
        const char *poll_source = NULL;

        if (read_config_text(LOG_DIR "/loading-cover-poll-ms.txt",
                    "data/loading-cover-poll-ms.txt",
                    poll_buf, sizeof(poll_buf), &poll_source)) {
            char *end = NULL;
            long parsed = strtol(poll_buf, &end, 10);

            if (end != poll_buf && *end == '\0' && parsed >= 100 && parsed <= 2000) {
                g_loading_paint_probe_interval_ms = (int)parsed;
            } else {
                app_log("GATE0_LOADING_COVER_POLL_INVALID raw=%s fallback_ms=500",
                        poll_buf);
            }
        }
        app_log("GATE0_LOADING_COVER_POLL interval_ms=%d source=%s",
                g_loading_paint_probe_interval_ms,
                poll_source ? poll_source : "default");
    }

    snprintf(native_dir, sizeof(native_dir), "/apps/%s/native", package_name);
    snprintf(lib_dir, sizeof(lib_dir), "%s/lib", native_dir);
    snprintf(exec_dir, sizeof(exec_dir), "%s/libexec/wpe-webkit-2.0", native_dir);
    snprintf(gio_modules_dir, sizeof(gio_modules_dir), "%s/gio/modules", lib_dir);
    snprintf(ca_cert_file, sizeof(ca_cert_file), "%s/cacert.pem", lib_dir);
    snprintf(shared_ca_cert_file, sizeof(shared_ca_cert_file), "%s", SHARED_CA_CERT_FILE);
    snprintf(web_process, sizeof(web_process), "%s/WPEWebProcess", exec_dir);
    snprintf(network_process, sizeof(network_process), "%s/WPENetworkProcess", exec_dir);
    snprintf(wpe_lib_runtime_dir, sizeof(wpe_lib_runtime_dir), "%s/wpe-webkit-2.0", lib_dir);
    snprintf(wpe_libexec_runtime_dir, sizeof(wpe_libexec_runtime_dir), "%s/libexec/wpe-webkit-2.0", native_dir);
    snprintf(injected_bundle, sizeof(injected_bundle), "%s/injected-bundle/libWPEInjectedBundle.so", wpe_lib_runtime_dir);

    if (old_library_path && old_library_path[0]) {
        snprintf(library_path, sizeof(library_path), "%s:%s", lib_dir, old_library_path);
    } else {
        snprintf(library_path, sizeof(library_path), "%s", lib_dir);
    }

    setenv("LD_LIBRARY_PATH", library_path, 1);
    setenv("WEBKIT_EXEC_PATH", exec_dir, 1);
    setenv("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS", "1", 0);
    /* b119 production-v1 promotes the stable DFG+concurrent device profile.
     * FTL remains off; SAFE_MODE=1 returns to baseline, serial compilation
     * and the conservative GPU/network envelope without replacing the BAR. */
    {
        /* jsc-jit takes off | on (baseline) | dfg (production default).
         * dfg adds the optimizing tier for hydration-heavy pages (naver's
         * buttons/indices are JS output); FTL stays off, concurrency is an
         * explicit default-off A/B knob, and polling traps stay on. */
        char jit_buf[16];
        char regexp_buf[16];
        char concurrent_buf[16];
        const char *jit_source = NULL;
        const char *regexp_source = NULL;
        const char *concurrent_source = NULL;
        bool jit_on = true;
        bool jit_dfg = true;
        bool regexp_jit = false;
        bool concurrent_jit = true;

        if (read_config_text(LOG_DIR "/jsc-jit.txt", "data/jsc-jit.txt",
                    jit_buf, sizeof(jit_buf), &jit_source)) {
            if (strcasecmp(jit_buf, "off") == 0 || jit_buf[0] == '0')
                jit_on = false;
            else if (strcasecmp(jit_buf, "dfg") == 0)
                jit_dfg = true;
            else
                jit_dfg = false;
        }
        if (read_config_text(LOG_DIR "/jsc-regexp-jit.txt",
                    "data/jsc-regexp-jit.txt",
                    regexp_buf, sizeof(regexp_buf), &regexp_source))
            regexp_jit = browser_text_is_true(regexp_buf);
        if (read_config_text(LOG_DIR "/jsc-concurrent-jit.txt",
                    "data/jsc-concurrent-jit.txt",
                    concurrent_buf, sizeof(concurrent_buf), &concurrent_source))
            concurrent_jit = browser_text_is_true(concurrent_buf);
        setenv("JSC_useJIT", jit_on ? "true" : "false", 1);
        setenv("JSC_useBaselineJIT", jit_on ? "true" : "false", 1);
        setenv("JSC_usePollingTraps", jit_on ? "true" : "false", 1);
        setenv("JSC_useDFGJIT", (jit_on && jit_dfg) ? "true" : "false", 1);
        setenv("JSC_useFTLJIT", "false", 1);
        setenv("JSC_useOMGJIT", "false", 1);
        setenv("JSC_useRegExpJIT", (jit_on && regexp_jit) ? "true" : "false", 1);
        setenv("JSC_useConcurrentJIT", (jit_on && concurrent_jit) ? "true" : "false", 1);
        setenv("JSC_useWebAssembly", "false", 1);
        /* b66: JSC_watchdog removed - it armed an 8s timer in the APP
         * process's smoke-test VM too, which fired into the idle VM and
         * segfaulted the app ~9.8s after launch (b65 was unlaunchable). */
        app_log("GATE8_JSC_JIT baseline=%d dfg=%d regexp=%d concurrent=%d jit_source=%s regexp_source=%s concurrent_source=%s",
                jit_on ? 1 : 0, (jit_on && jit_dfg) ? 1 : 0,
                (jit_on && regexp_jit) ? 1 : 0,
                (jit_on && concurrent_jit) ? 1 : 0,
                jit_source ? jit_source : "default-dfg",
                regexp_source ? regexp_source : "default-off",
                concurrent_source ? concurrent_source : "default-on");
    }
    {
        /* Diagnostic only. Compile-time reporting is disabled by default
         * because child stderr volume and formatting perturb load timing. */
        char report_buf[24];
        const char *report_source = NULL;
        bool report_baseline = false;
        bool report_dfg = false;

        if (read_config_text(LOG_DIR "/jsc-compile-report.txt",
                    "data/jsc-compile-report.txt",
                    report_buf, sizeof(report_buf), &report_source)) {
            if (strcasecmp(report_buf, "baseline") == 0) {
                report_baseline = true;
            } else if (strcasecmp(report_buf, "dfg") == 0) {
                report_dfg = true;
            } else if (strcasecmp(report_buf, "all") == 0 ||
                    browser_text_is_true(report_buf)) {
                report_baseline = true;
                report_dfg = true;
            }
        }
        setenv("JSC_reportBaselineCompileTimes",
                report_baseline ? "true" : "false", 1);
        setenv("JSC_reportDFGCompileTimes",
                report_dfg ? "true" : "false", 1);
        app_log("GATE8_JSC_COMPILE_REPORT baseline=%d dfg=%d source=%s",
                report_baseline ? 1 : 0, report_dfg ? 1 : 0,
                report_source ? report_source : "default-off");
    }
    {
        /* 100 is upstream policy. 75 and 50 compile hot code sooner; keep
         * this independent from the JIT tier switch for clean A/B tests. */
        char scale_buf[16];
        const char *scale_source = NULL;
        static char scale_env[16];
        long scale_percent = 100;

        if (read_config_text(LOG_DIR "/jsc-jit-scale.txt",
                    "data/jsc-jit-scale.txt",
                    scale_buf, sizeof(scale_buf), &scale_source)) {
            char *end = NULL;
            long parsed = strtol(scale_buf, &end, 10);
            if (end != scale_buf && *end == '\0' &&
                    (parsed == 50 || parsed == 75 || parsed == 100))
                scale_percent = parsed;
            else
                app_log("GATE8_JSC_JIT_SCALE_INVALID raw=%s fallback=100",
                        scale_buf);
        }
        snprintf(scale_env, sizeof(scale_env), "%.2f",
                (double)scale_percent / 100.0);
        setenv("JSC_jitPolicyScale", scale_env, 1);
        app_log("GATE8_JSC_JIT_SCALE percent=%ld env=%s source=%s",
                scale_percent, scale_env,
                scale_source ? scale_source : "default");
    }
    {
        /* Optional exact pre-scale warm-up thresholds. JSC applies
         * jitPolicyScale after parsing these values, so a configured 500
         * with scale=75 becomes an effective threshold near 375. "default"
         * leaves the upstream 2.40.5 value untouched. */
        char baseline_buf[24];
        char dfg_buf[24];
        const char *baseline_source = NULL;
        const char *dfg_source = NULL;
        static char baseline_env[24];
        static char dfg_env[24];
        long baseline_threshold = -1;
        long dfg_threshold = -1;

        if (read_config_text(LOG_DIR "/jsc-baseline-threshold.txt",
                    "data/jsc-baseline-threshold.txt",
                    baseline_buf, sizeof(baseline_buf), &baseline_source) &&
                strcasecmp(baseline_buf, "default") != 0) {
            char *end = NULL;
            long parsed = strtol(baseline_buf, &end, 10);
            if (end != baseline_buf && *end == '\0' && parsed >= 10 && parsed <= 5000)
                baseline_threshold = parsed;
            else
                app_log("GATE8_JSC_BASELINE_THRESHOLD_INVALID raw=%s fallback=default",
                        baseline_buf);
        }
        if (read_config_text(LOG_DIR "/jsc-dfg-threshold.txt",
                    "data/jsc-dfg-threshold.txt",
                    dfg_buf, sizeof(dfg_buf), &dfg_source) &&
                strcasecmp(dfg_buf, "default") != 0) {
            char *end = NULL;
            long parsed = strtol(dfg_buf, &end, 10);
            if (end != dfg_buf && *end == '\0' && parsed >= 20 && parsed <= 20000)
                dfg_threshold = parsed;
            else
                app_log("GATE8_JSC_DFG_THRESHOLD_INVALID raw=%s fallback=default",
                        dfg_buf);
        }

        unsetenv("JSC_thresholdForJITAfterWarmUp");
        unsetenv("JSC_thresholdForOptimizeAfterWarmUp");
        unsetenv("JSC_thresholdForOptimizeAfterLongWarmUp");
        unsetenv("JSC_thresholdForOptimizeSoon");
        if (baseline_threshold >= 0) {
            snprintf(baseline_env, sizeof(baseline_env), "%ld", baseline_threshold);
            setenv("JSC_thresholdForJITAfterWarmUp", baseline_env, 1);
        }
        if (dfg_threshold >= 0) {
            snprintf(dfg_env, sizeof(dfg_env), "%ld", dfg_threshold);
            setenv("JSC_thresholdForOptimizeAfterWarmUp", dfg_env, 1);
            setenv("JSC_thresholdForOptimizeAfterLongWarmUp", dfg_env, 1);
            setenv("JSC_thresholdForOptimizeSoon", dfg_env, 1);
        }
        app_log("GATE8_JSC_THRESHOLDS baseline=%s dfg=%s scale_applies=1 baseline_source=%s dfg_source=%s",
                baseline_threshold >= 0 ? baseline_env : "default",
                dfg_threshold >= 0 ? dfg_env : "default",
                baseline_source ? baseline_source : "default",
                dfg_source ? dfg_source : "default");
    }
    {
        /* The QNX Nettle build cannot auto-detect ARM features through
         * /proc/cpuinfo. The patched library accepts this explicit profile;
         * legacy is the instant rollback. */
        char nettle_buf[32];
        const char *nettle_source = NULL;
        bool armv7_neon = false;

        if (read_config_text(LOG_DIR "/nettle-mode.txt", "data/nettle-mode.txt",
                    nettle_buf, sizeof(nettle_buf), &nettle_source)) {
            if (strcasecmp(nettle_buf, "legacy") == 0 || nettle_buf[0] == '0')
                armv7_neon = false;
            else if (strcasecmp(nettle_buf, "armv7-neon") == 0 ||
                    browser_text_is_true(nettle_buf))
                armv7_neon = true;
            else if (strcasecmp(nettle_buf, "armv7-neon") != 0 &&
                    !browser_text_is_true(nettle_buf))
                app_log("GATE8_NETTLE_MODE_INVALID raw=%s fallback=legacy",
                        nettle_buf);
        }
        if (armv7_neon)
            setenv("NETTLE_FAT_OVERRIDE", "arch:7,neon", 1);
        else
            unsetenv("NETTLE_FAT_OVERRIDE");
        unsetenv("NETTLE_FAT_VERBOSE");
        app_log("GATE8_NETTLE_MODE mode=%s override=%s source=%s",
                armv7_neon ? "armv7-neon" : "legacy",
                getenv("NETTLE_FAT_OVERRIDE") ? getenv("NETTLE_FAT_OVERRIDE") : "none",
                nettle_source ? nettle_source : "default-legacy");
    }
    /* b70: JSC_forceRAMSize=128MB made the GC thrash through the whole
     * hydration (naver's hydrated heap wants more than a "128MB machine"
     * allows) - slowness the JIT tiers could not buy back. The phone has
     * ~1GB free and the staged governor plus MemoryPressureHandler guard
     * the real budget. b88 uses Berry's proven 512MB envelope to reduce GC
     * churn; jsc-ram.txt (MB, 64-1024) overrides. */
    {
        char ram_buf[16];
        const char *ram_source = NULL;
        static char ram_env[24];
        long long ram_mb = 512;

        if (read_config_text(LOG_DIR "/jsc-ram.txt", "data/jsc-ram.txt",
                    ram_buf, sizeof(ram_buf), &ram_source)) {
            char *end = NULL;
            long parsed = strtol(ram_buf, &end, 10);
            if (end != ram_buf && parsed >= 64 && parsed <= 1024)
                ram_mb = parsed;
        }
        snprintf(ram_env, sizeof(ram_env), "%lld", ram_mb << 20);
        setenv("JSC_forceRAMSize", ram_env, 1);
        app_log("GATE8_JSC_RAM_CAP mb=%lld source=%s", ram_mb,
                ram_source ? ram_source : "default");
    }
    /* rlimit caps are a last-resort fuse only. AS/DATA stay disabled and
     * FREEMEM stays at the proven 850: QNX counts the WebProcess's large
     * startup VA reservations against these limits, so AS=1024 and
     * FREEMEM=350 both made execv fail with ENOMEM (instant crash loop on
     * 2026-07-08). Staying inside a healthy band is the job of the staged
     * governor and of WebKit's own MemoryPressureHandler (with the QNX
     * memoryFootprint fix), not of hard caps. Tunable via config files. */
    {
        char rlimit_buf[64];
        const char *rlimit_source = NULL;
        const char *as_mb = "0";
        const char *data_mb = "0";
        /* b40: default off. The wrapper rlimit never prevented the kernel
         * resets (they reproduce with it disabled) and it is the only
         * WebProcess-vs-app environment difference in the GL OOM era. */
        const char *freemem_permille = "0";
        static char as_override[16];
        static char data_override[16];
        static char freemem_override[16];

        if (read_config_text(LOG_DIR "/rlimit-as-mb.txt", "data/rlimit-as-mb.txt",
                    rlimit_buf, sizeof(rlimit_buf), &rlimit_source)) {
            snprintf(as_override, sizeof(as_override), "%s", rlimit_buf);
            as_mb = as_override;
        }
        if (read_config_text(LOG_DIR "/rlimit-data-mb.txt", "data/rlimit-data-mb.txt",
                    rlimit_buf, sizeof(rlimit_buf), &rlimit_source)) {
            snprintf(data_override, sizeof(data_override), "%s", rlimit_buf);
            data_mb = data_override;
        }
        if (read_config_text(LOG_DIR "/rlimit-freemem-permille.txt", "data/rlimit-freemem-permille.txt",
                    rlimit_buf, sizeof(rlimit_buf), &rlimit_source)) {
            snprintf(freemem_override, sizeof(freemem_override), "%s", rlimit_buf);
            freemem_permille = freemem_override;
        }

        setenv("BB10_WPE_RLIMIT_AS_MB", as_mb, 1);
        setenv("BB10_WPE_RLIMIT_DATA_MB", data_mb, 1);
        setenv("BB10_WPE_RLIMIT_FREEMEM_PERMILLE", freemem_permille, 1);
            app_log("GATE8_WPE_RLIMIT_ENV as_mb=%s data_mb=%s freemem_permille=%s",
                as_mb, data_mb, freemem_permille);
    }
    {
        char ds_buf[16];
        const char *ds_source = NULL;
        static char ds_env[8];

        if (read_config_text(LOG_DIR "/render-downscale.txt", "data/render-downscale.txt",
                    ds_buf, sizeof(ds_buf), &ds_source)) {
            char *end = NULL;
            long parsed = strtol(ds_buf, &end, 10);
            if (end != ds_buf && parsed >= 1 && parsed <= 4) {
                g_render_scale_pct = (int)parsed * 100; /* legacy factor */
            } else if (end != ds_buf && parsed >= 100 && parsed <= 400) {
                g_render_scale_pct = (int)parsed;
            }
        }
        snprintf(ds_env, sizeof(ds_env), "%d", g_render_scale_pct);
        setenv("BB10_WPE_RENDER_SCALE_PCT", ds_env, 1);
        app_log("GATE9_RENDER_SCALE pct=%d source=%s view=%dx%d",
                g_render_scale_pct, ds_source ? ds_source : "default",
                BROWSER_DEFAULT_VIEW_WIDTH * 100 / g_render_scale_pct,
                BROWSER_DEFAULT_VIEW_HEIGHT * 100 / g_render_scale_pct);
    }
    {
        /* b87: match Berry's density-aware half-resolution profile. This is
         * consumed by the app through libwpe's dispatch API; exporting it as
         * well keeps child diagnostics and optional backend code consistent. */
        char dsf_buf[24];
        const char *dsf_source = NULL;
        static char dsf_env[24];

        if (read_config_text(LOG_DIR "/device-scale-factor.txt",
                    "data/device-scale-factor.txt",
                    dsf_buf, sizeof(dsf_buf), &dsf_source)) {
            char *end = NULL;
            double parsed = strtod(dsf_buf, &end);
            if (end != dsf_buf && *end == '\0' && parsed >= 0.5 && parsed <= 4.0) {
                g_device_scale_factor = (float)parsed;
            }
        }
        snprintf(dsf_env, sizeof(dsf_env), "%.2f", (double)g_device_scale_factor);
        setenv("WPE_DEVICE_SCALE_FACTOR", dsf_env, 1);
        app_log("GATE9_DEVICE_SCALE factor=%.2f source=%s",
                (double)g_device_scale_factor,
                dsf_source ? dsf_source : "default");
    }
    {
        /* Berry serializes Nicosia painting on this dual-core device. Keep
         * it runtime-tunable so the old and Berry-like profiles need no WPE
         * rebuild. */
        char thread_buf[16];
        const char *thread_source = NULL;
        static char thread_env[16];

        if (read_config_text(LOG_DIR "/nicosia-painting-threads.txt",
                    "data/nicosia-painting-threads.txt",
                    thread_buf, sizeof(thread_buf), &thread_source)) {
            char *end = NULL;
            long parsed = strtol(thread_buf, &end, 10);
            if (end != thread_buf && *end == '\0' && parsed >= 0 && parsed <= 8) {
                g_nicosia_painting_threads = (int)parsed;
            }
        }
        snprintf(thread_env, sizeof(thread_env), "%d", g_nicosia_painting_threads);
        setenv("WEBKIT_NICOSIA_PAINTING_THREADS", thread_env, 1);
        app_log("GATE9_NICOSIA_PAINTING_THREADS count=%d source=%s",
                g_nicosia_painting_threads,
                thread_source ? thread_source : "default");
    }
    {
        /* b64: upload drain budget for the child's tile-upload path. Every
         * budget's worth of texture bands forces a glFinish so a first-paint
         * burst can never queue unbounded in the 2012 driver (the death mode
         * the DOM probe was accidentally preventing). upload-budget.txt:
         * bytes, 0 disables, default 1MB. */
        char ub_buf[24];
        const char *ub_source = NULL;
        static char ub_env[24];
        long long ub_bytes = 1024 * 1024;

        if (read_config_text(LOG_DIR "/upload-budget.txt", "data/upload-budget.txt",
                    ub_buf, sizeof(ub_buf), &ub_source)) {
            char *end = NULL;
            long long parsed = strtoll(ub_buf, &end, 10);
            if (end != ub_buf && parsed >= 0 && parsed <= (64LL << 20))
                ub_bytes = parsed;
        }
        snprintf(ub_env, sizeof(ub_env), "%lld", ub_bytes);
        setenv("BB10_WPE_UPLOAD_FINISH_BYTES", ub_env, 1);
        app_log("GATE9_UPLOAD_BUDGET bytes=%lld source=%s", ub_bytes,
                ub_source ? ub_source : "default");
    }
    {
        /* b83: texture upload band size (default 128KB - the b34-proven
         * split). upload-band-kb.txt 32..1024; values near 1024 approach a
         * whole 512px tile per call, the pattern that killed b34-era
         * builds, so raise stepwise and only after a JIT-stable soak. */
        char band_buf[16];
        const char *band_source = NULL;
        static char band_env[16];
        long band_kb = 128;

        if (read_config_text(LOG_DIR "/upload-band-kb.txt", "data/upload-band-kb.txt",
                    band_buf, sizeof(band_buf), &band_source)) {
            char *end = NULL;
            long parsed = strtol(band_buf, &end, 10);
            if (end != band_buf && parsed >= 32 && parsed <= 1024)
                band_kb = parsed;
        }
        snprintf(band_env, sizeof(band_env), "%ld", band_kb);
        setenv("BB10_WPE_UPLOAD_BAND_KB", band_env, 1);
        app_log("GATE9_UPLOAD_BAND kb=%ld source=%s", band_kb,
                band_source ? band_source : "default");
    }
    {
        /* b78: child stdio log destination (vm_pageio mitigation). */
        char cl_buf[120];
        const char *cl_source = NULL;

        if (read_config_text(LOG_DIR "/child-log-dir.txt", "data/child-log-dir.txt",
                    cl_buf, sizeof(cl_buf), &cl_source) && cl_buf[0]) {
            if (strcasecmp(cl_buf, "flash") == 0)
                snprintf(g_child_log_dir, sizeof(g_child_log_dir), "%s", SANDBOX_LOG_DIR);
            else
                snprintf(g_child_log_dir, sizeof(g_child_log_dir), "%s", cl_buf);
        }
        if (strcmp(g_child_log_dir, SANDBOX_LOG_DIR) != 0)
            setenv("BB10_WPE_CHILD_LOG_DIR", g_child_log_dir, 1);
        else
            unsetenv("BB10_WPE_CHILD_LOG_DIR");
        app_log("GATE8_CHILD_LOG_DIR dir=%s source=%s", g_child_log_dir,
                cl_source ? cl_source : "default");
    }
    {
        /* b98: WebKit/libsoup runtime tuning. The defaults preserve upstream
         * WPE 2.40.5 behavior; after this one WPE rebuild the values can be
         * A/B tested from shared storage without another relink. */
        char per_host_buf[16];
        char total_buf[16];
        char memory_buf[16];
        char trace_buf[16];
        char ipc_trace_buf[16];
        const char *per_host_source = NULL;
        const char *total_source = NULL;
        const char *memory_source = NULL;
        const char *trace_source = NULL;
        const char *ipc_trace_source = NULL;
        static char per_host_env[16];
        static char total_env[16];
        static char memory_env[16];
        long per_host = 8;
        long total = 32;
        long memory_mb = 64;
        bool network_trace = false;
        bool ipc_trace = false;

        if (read_config_text(LOG_DIR "/max-connections-per-host.txt",
                    "data/max-connections-per-host.txt",
                    per_host_buf, sizeof(per_host_buf), &per_host_source)) {
            char *end = NULL;
            long parsed = strtol(per_host_buf, &end, 10);
            if (end != per_host_buf && *end == '\0' && parsed >= 1 && parsed <= 32)
                per_host = parsed;
        }
        if (read_config_text(LOG_DIR "/max-connections-total.txt",
                    "data/max-connections-total.txt",
                    total_buf, sizeof(total_buf), &total_source)) {
            char *end = NULL;
            long parsed = strtol(total_buf, &end, 10);
            if (end != total_buf && *end == '\0' && parsed >= 8 && parsed <= 128)
                total = parsed;
        }
        if (read_config_text(LOG_DIR "/memory-resource-cache-mb.txt",
                    "data/memory-resource-cache-mb.txt",
                    memory_buf, sizeof(memory_buf), &memory_source)) {
            char *end = NULL;
            long parsed = strtol(memory_buf, &end, 10);
            if (end != memory_buf && *end == '\0' && parsed >= 0 && parsed <= 128)
                memory_mb = parsed;
        }
        if (read_config_text(LOG_DIR "/network-trace.txt", "data/network-trace.txt",
                    trace_buf, sizeof(trace_buf), &trace_source))
            network_trace = browser_text_is_true(trace_buf);
        if (read_config_text(LOG_DIR "/webkit-ipc-trace.txt", "data/webkit-ipc-trace.txt",
                    ipc_trace_buf, sizeof(ipc_trace_buf), &ipc_trace_source))
            ipc_trace = browser_text_is_true(ipc_trace_buf);

        snprintf(per_host_env, sizeof(per_host_env), "%ld", per_host);
        snprintf(total_env, sizeof(total_env), "%ld", total);
        snprintf(memory_env, sizeof(memory_env), "%ld", memory_mb);
        setenv("BB10_WPE_MAX_CONNECTIONS_PER_HOST", per_host_env, 1);
        setenv("BB10_WPE_MAX_CONNECTIONS_TOTAL", total_env, 1);
        setenv("BB10_WPE_MEMORY_RESOURCE_CACHE_MB", memory_env, 1);
        setenv("BB10_WPE_NETWORK_TRACE", network_trace ? "1" : "0", 1);
        setenv("BB10_WPE_IPC_TRACE", ipc_trace ? "1" : "0", 1);
        app_log("GATE5_NETWORK_TUNING per_host=%ld total=%ld memory_cache_mb=%ld memory_cache_mode=%s disk_cache=0 network_trace=%d ipc_trace=%d sources=%s,%s,%s,%s,%s",
                per_host, total, memory_mb, memory_mb < 0 ? "auto" : "exact",
                network_trace ? 1 : 0, ipc_trace ? 1 : 0,
                per_host_source ? per_host_source : "default-8",
                total_source ? total_source : "default-32",
                memory_source ? memory_source : "default-64",
                trace_source ? trace_source : "default-off",
                ipc_trace_source ? ipc_trace_source : "default-off");
    }
    {
        /* b76/b88: discard only queued tile updates that a newer update
         * fully covers. It is now default-on for the native-resolution fast
         * profile; tile-coalesce.txt=off remains the instant rollback. */
        char coalesce_buf[16];
        const char *coalesce_source = NULL;
        bool coalesce_enabled = true;

        if (read_config_text(TILE_COALESCE_FILE, SANDBOX_TILE_COALESCE_FILE,
                    coalesce_buf, sizeof(coalesce_buf), &coalesce_source)) {
            coalesce_enabled = browser_text_is_true(coalesce_buf);
        }
        setenv("BB10_WPE_COALESCE_TILE_UPDATES",
                coalesce_enabled ? "1" : "0", 1);
        app_log("GATE9_TILE_COALESCE enabled=%d source=%s",
                coalesce_enabled ? 1 : 0,
                coalesce_source ? coalesce_source : "default-on");
    }
    {
        char smoke_buf[16];
        const char *smoke_source = NULL;

        g_startup_smoke_enabled = false;
        if (read_config_text(STARTUP_SMOKE_FILE, SANDBOX_STARTUP_SMOKE_FILE,
                    smoke_buf, sizeof(smoke_buf), &smoke_source)) {
            g_startup_smoke_enabled = browser_text_is_true(smoke_buf);
        }
        app_log("GATE3_STARTUP_SMOKE enabled=%d source=%s",
                g_startup_smoke_enabled ? 1 : 0,
                smoke_source ? smoke_source : "default-off");
    }
    snprintf(wpe_window_group, sizeof(wpe_window_group), "%ld", (long)getpid());
    snprintf(wpe_web_x, sizeof(wpe_web_x), "%d", 0);
    snprintf(wpe_web_y, sizeof(wpe_web_y), "%d", BROWSER_TOOLBAR_HEIGHT);
    snprintf(wpe_web_width, sizeof(wpe_web_width), "%d", BROWSER_DEFAULT_VIEW_WIDTH * 100 / g_render_scale_pct);
    snprintf(wpe_web_height, sizeof(wpe_web_height), "%d", BROWSER_DEFAULT_VIEW_HEIGHT * 100 / g_render_scale_pct);
    setenv("BB10_WPE_WINDOW_GROUP", wpe_window_group, 1);
    setenv("BB10_WPE_WEB_X", wpe_web_x, 1);
    setenv("BB10_WPE_WEB_Y", wpe_web_y, 1);
    setenv("BB10_WPE_WEB_WIDTH", wpe_web_width, 1);
    setenv("BB10_WPE_WEB_HEIGHT", wpe_web_height, 1);
    snprintf(g_wpe_pacing_file, sizeof(g_wpe_pacing_file),
            "/dev/shmem/bb10browser-pacing-%ld.txt", (long)getpid());
    setenv("BB10_WPE_PACING_FILE", g_wpe_pacing_file, 1);
    /* Compositor frame pacing (backend BB10_WPE_MIN_FRAME_MS): naver's
     * JS animation storm right after commit is the prime suspect for the
     * GPU-side kernel resets, so cap rendering at 20fps by default. b80
     * also seeds the per-session RAM pacing file before any child exists. */
    {
        char frame_buf[32];
        const char *frame_source = NULL;
        const char *min_frame_ms = "50";
        static char frame_override[16];

        if (read_config_text(LOG_DIR "/min-frame-ms.txt", "data/min-frame-ms.txt",
                    frame_buf, sizeof(frame_buf), &frame_source)) {
            char *end = NULL;
            long parsed = strtol(frame_buf, &end, 10);
            if (end != frame_buf && parsed >= 0 && parsed <= 600) {
                snprintf(frame_override, sizeof(frame_override), "%ld", parsed);
                min_frame_ms = frame_override;
            }
        }
        setenv("BB10_WPE_MIN_FRAME_MS", min_frame_ms, 1);
        write_wpe_pacing_file(atoi(min_frame_ms), "startup");
        app_log("GATE9_FRAME_CAP min_frame_ms=%s pacing_file=%s",
                min_frame_ms, g_wpe_pacing_file);
    }
    /* GPU completion fence (glFinish before selected frame-complete acks).
     * gpu-fence.txt=0 disables; N waits every Nth frame. */
    {
        /* b88: move cautiously from the stable interval 3 to 4. The 64MB
         * upload drain still bounds long texture bursts, while one fewer
         * frame wait should expose whether frame fencing is the remaining
         * visible-paint bottleneck. */
        char fence_buf[16];
        const char *fence_source = NULL;
        static char fence_env[8];
        int fence_interval = 4;

        if (read_config_text(LOG_DIR "/gpu-fence.txt", "data/gpu-fence.txt",
                    fence_buf, sizeof(fence_buf), &fence_source)) {
            char *end = NULL;
            long parsed = strtol(fence_buf, &end, 10);
            if (end != fence_buf && parsed >= 0 && parsed <= 30)
                fence_interval = (int)parsed;
        }
        snprintf(fence_env, sizeof(fence_env), "%d", fence_interval);
        setenv("BB10_WPE_GPU_FENCE", fence_env, 1);
        app_log("GATE9_GPU_FENCE interval=%d source=%s", fence_interval,
                fence_source ? fence_source : "default");
    }
    /* GPU live-texture budget for the WebKit backpressure patch: over this,
     * prefetch tiles wait and pooled textures are shed until memory frees. */
    {
        char budget_buf[32];
        const char *budget_source = NULL;
        const char *budget_mb = "64";
        static char budget_override[16];

        if (read_config_text(LOG_DIR "/texture-budget-mb.txt", "data/texture-budget-mb.txt",
                    budget_buf, sizeof(budget_buf), &budget_source)) {
            char *end = NULL;
            long parsed = strtol(budget_buf, &end, 10);
            if (end != budget_buf && parsed >= 8 && parsed <= 512) {
                snprintf(budget_override, sizeof(budget_override), "%ld", parsed);
                budget_mb = budget_override;
            }
        }
        setenv("BB10_WPE_TEXTURE_BUDGET_MB", budget_mb, 1);
        app_log("GATE9_TEXTURE_BUDGET mb=%s", budget_mb);
    }
    setenv("LANG", "en_US.UTF-8", 1);
    setenv("LC_ALL", "en_US.UTF-8", 1);
    setenv("LC_CTYPE", "en_US.UTF-8", 1);
    setenv("CHARSET", "UTF-8", 1);
    setenv("G_FILENAME_ENCODING", "UTF-8", 1);
    active_locale = setlocale(LC_ALL, "");
    if (!active_locale) {
        setenv("LANG", "C.UTF-8", 1);
        setenv("LC_ALL", "C.UTF-8", 1);
        setenv("LC_CTYPE", "C.UTF-8", 1);
        active_locale = setlocale(LC_ALL, "");
    }
    if (!active_locale) {
        setenv("LANG", "UTF-8", 1);
        setenv("LC_ALL", "UTF-8", 1);
        setenv("LC_CTYPE", "UTF-8", 1);
        active_locale = setlocale(LC_ALL, "");
    }
    snprintf(dbus_session_address, sizeof(dbus_session_address), "unix:path=%s/data/no-dbus-session", home ? home : ".");
    snprintf(dbus_system_address, sizeof(dbus_system_address), "unix:path=%s/data/no-dbus-system", home ? home : ".");
    snprintf(xdg_cache_home, sizeof(xdg_cache_home), "%s/data/cache", home ? home : ".");
    snprintf(fontconfig_cache_dir, sizeof(fontconfig_cache_dir), "%s/fontconfig", xdg_cache_home);
    mkdir_if_needed(xdg_cache_home);
    mkdir_if_needed(fontconfig_cache_dir);

    setenv("GIO_USE_VFS", "local", 1);
    setenv("GIO_USE_TLS", "gnutls", 1);
    setenv("GIO_EXTRA_MODULES", gio_modules_dir, 1);
    setenv("GIO_MODULE_DIR", gio_modules_dir, 1);
    setenv("XDG_CACHE_HOME", xdg_cache_home, 1);
    setenv("FONTCONFIG_CACHE_PATH", fontconfig_cache_dir, 1);
    setenv("FC_CACHEDIR", fontconfig_cache_dir, 1);
    errno = 0;
    if (copy_file_contents(ca_cert_file, shared_ca_cert_file) == 0) {
        app_log("ca bundle staged source=%s dest=%s", ca_cert_file, shared_ca_cert_file);
    } else {
        app_log("ca bundle stage failed source=%s dest=%s errno=%d", ca_cert_file, shared_ca_cert_file, errno);
    }
    setenv("SSL_CERT_FILE", shared_ca_cert_file, 1);
    setenv("G_TLS_CA_FILE", shared_ca_cert_file, 1);
    setenv("GSETTINGS_BACKEND", "memory", 1);
    setenv("DBUS_SESSION_BUS_ADDRESS", dbus_session_address, 1);
    setenv("DBUS_SYSTEM_BUS_ADDRESS", dbus_system_address, 1);
    app_log("GATE6_VISUAL_ENV group=%s position=%s,%s size=%sx%s",
            wpe_window_group, wpe_web_x, wpe_web_y, wpe_web_width, wpe_web_height);

    errno = 0;
    tmp_mkdir_rc = mkdir_if_needed("/tmp");
    tmp_mkdir_errno = errno;
    app_log("runtime tmp mkdir rc=%d errno=%d", tmp_mkdir_rc, tmp_mkdir_errno);
    ensure_runtime_symlink("data/wpe-lib", wpe_lib_runtime_dir);
    ensure_runtime_symlink("data/wpe-webkit-2.0", wpe_libexec_runtime_dir);
    ensure_runtime_symlink("/tmp/wpe-lib", wpe_lib_runtime_dir);
    ensure_runtime_symlink("/tmp/wpe-webkit-2.0", wpe_libexec_runtime_dir);

    app_log("wpe env package=%s native=%s exec=%s old_ld=%s new_ld=%s locale=%s lang=%s language=%s lc_all=%s charset=%s gio_vfs=%s gio_tls=%s gio_modules=%s ssl_cert=%s cache=%s fontconfig_cache=%s dbus_session=%s",
            package_name,
            native_dir,
            exec_dir,
            old_library_path ? old_library_path : "unset",
            getenv("LD_LIBRARY_PATH") ? getenv("LD_LIBRARY_PATH") : "unset",
            active_locale ? active_locale : "unset",
            getenv("LANG") ? getenv("LANG") : "unset",
            getenv("LANGUAGE") ? getenv("LANGUAGE") : "unset",
            getenv("LC_ALL") ? getenv("LC_ALL") : "unset",
            getenv("CHARSET") ? getenv("CHARSET") : "unset",
            getenv("GIO_USE_VFS") ? getenv("GIO_USE_VFS") : "unset",
            getenv("GIO_USE_TLS") ? getenv("GIO_USE_TLS") : "unset",
            getenv("GIO_EXTRA_MODULES") ? getenv("GIO_EXTRA_MODULES") : "unset",
            getenv("SSL_CERT_FILE") ? getenv("SSL_CERT_FILE") : "unset",
            getenv("XDG_CACHE_HOME") ? getenv("XDG_CACHE_HOME") : "unset",
            getenv("FONTCONFIG_CACHE_PATH") ? getenv("FONTCONFIG_CACHE_PATH") : "unset",
            getenv("DBUS_SESSION_BUS_ADDRESS") ? getenv("DBUS_SESSION_BUS_ADDRESS") : "unset");
    log_path_probe("native", native_dir);
    log_path_probe("lib", lib_dir);
    log_path_probe("webprocess", web_process);
    log_path_probe("networkprocess", network_process);
    log_path_probe("injected-bundle", injected_bundle);
    log_path_probe("shared-ca", shared_ca_cert_file);
    probe_random_api();
}

static void close_app_logs(void)
{
    app_log("log closing");
    flush_runtime_logs_if_due(true);

    if (g_crash_sandbox_fd >= 0) {
        close(g_crash_sandbox_fd);
        g_crash_sandbox_fd = -1;
    }
    if (g_crash_shared_fd >= 0) {
        close(g_crash_shared_fd);
        g_crash_shared_fd = -1;
    }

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
        return "Gate 3: WPE/WebKit loader smoke";
    case PORT_GATE_NETWORK:
        return "Gate 4: HTTPS/TLS smoke";
    case PORT_GATE_PRODUCT:
        return "Gate 5: single-tab shell";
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
    g_native_overlay_dirty = true;
    app_log("JSC_SMOKE_%s: %s", ok ? "OK" : "FAIL", state->jsc_status);
    fprintf(stderr, "JSC_SMOKE_%s: %s\n", ok ? "OK" : "FAIL", state->jsc_status);
}

static void set_wpe_status(app_state_t *state, bool ok, const char *format, ...)
{
    va_list args;

    state->wpe_smoke_ok = ok;

    va_start(args, format);
    vsnprintf(state->wpe_status, sizeof(state->wpe_status), format, args);
    va_end(args);

    state->wpe_smoke_ran = true;
    g_native_overlay_dirty = true;
    app_log("WPE_LOAD_%s: %s", ok ? "OK" : "FAIL", state->wpe_status);
    fprintf(stderr, "WPE_LOAD_%s: %s\n", ok ? "OK" : "FAIL", state->wpe_status);
}

static void set_browser_status(app_state_t *state, const char *format, ...)
{
    va_list args;

    va_start(args, format);
    vsnprintf(state->browser_status, sizeof(state->browser_status), format, args);
    va_end(args);

    g_native_overlay_dirty = true;
    app_log("BROWSER_STATUS: %s", state->browser_status);
}

static int browser_profile_size(int profile)
{
    int width;
    switch (profile) {
    case 1:
        width = 540;
        break;
    case 2:
        width = 420;
        break;
    case 0:
    default:
        width = 720;
        break;
    }
    return width * 100 / g_render_scale_pct;
}

static int browser_profile_height(int profile)
{
    if (profile == 0) {
        return BROWSER_DEFAULT_VIEW_HEIGHT * 100 / g_render_scale_pct;
    }

    return browser_profile_size(profile);
}

static const char *browser_mode_name(browser_mode_t mode)
{
    switch (mode) {
    case BROWSER_MODE_FULL_JS:
        return "full-js";
    case BROWSER_MODE_COMPAT_JS:
        return "compat-js";
    case BROWSER_MODE_SAFE_JS_OFF:
        return "safe-js-off";
    default:
        return "unknown";
    }
}

static browser_mode_t browser_parse_mode(const char *text)
{
    if (!text || !text[0]) {
        return BROWSER_MODE_COMPAT_JS;
    }

    if (strcasecmp(text, "full") == 0 || strcasecmp(text, "full-js") == 0 ||
            strcasecmp(text, "js") == 0 || strcasecmp(text, "on") == 0) {
        return BROWSER_MODE_FULL_JS;
    }
    if (strcasecmp(text, "safe") == 0 || strcasecmp(text, "safe-js-off") == 0 ||
            strcasecmp(text, "js-off") == 0 || strcasecmp(text, "off") == 0) {
        return BROWSER_MODE_SAFE_JS_OFF;
    }

    return BROWSER_MODE_COMPAT_JS;
}

static void browser_load_config(app_state_t *state)
{
    char buffer[BROWSER_UA_LEN];
    const char *source_path = NULL;

    state->browser_mode = BROWSER_MODE_COMPAT_JS;
    state->browser_mode_configured = false;
    state->browser_ua_configured = false;
    g_browser_use_webkit_default_ua = true;
    state->browser_ua[0] = '\0';

    if (read_config_text(MODE_FILE, SANDBOX_MODE_FILE, buffer, sizeof(buffer), &source_path)) {
        state->browser_mode = browser_parse_mode(buffer);
        state->browser_mode_configured = true;
        app_log("GATE5_MODE_CONFIG source=%s raw=%s mode=%s",
                source_path ? source_path : "(unknown)",
                buffer,
                browser_mode_name(state->browser_mode));
    } else {
        app_log("GATE5_MODE_CONFIG source=default mode=%s missing=%s,%s errno=%d",
                browser_mode_name(state->browser_mode), MODE_FILE, SANDBOX_MODE_FILE, errno);
    }

    if (read_config_text(UA_FILE, SANDBOX_UA_FILE, buffer, sizeof(buffer), &source_path)) {
        if (strcasecmp(buffer, "webkit") == 0 ||
                strcasecmp(buffer, "engine-default") == 0) {
            g_browser_use_webkit_default_ua = true;
            state->browser_ua[0] = '\0';
        } else if (strcasecmp(buffer, "bb10") == 0 || strcasecmp(buffer, "legacy-bb10") == 0) {
            snprintf(state->browser_ua, sizeof(state->browser_ua), "%s", BROWSER_LEGACY_BB10_UA);
        } else if (strcasecmp(buffer, "android") == 0 || strcasecmp(buffer, "default") == 0) {
            snprintf(state->browser_ua, sizeof(state->browser_ua), "%s", BROWSER_MOBILE_UA);
        } else {
            snprintf(state->browser_ua, sizeof(state->browser_ua), "%s", buffer);
        }
        state->browser_ua_configured = true;
        app_log("GATE5_UA_CONFIG source=%s raw=%s effective=%s",
                source_path ? source_path : "(unknown)",
                buffer,
                g_browser_use_webkit_default_ua ? "webkit-default" : state->browser_ua);
    } else {
        app_log("GATE5_UA_CONFIG source=default effective=%s missing=%s,%s errno=%d",
                g_browser_use_webkit_default_ua ? "webkit-default" : state->browser_ua,
                UA_FILE, SANDBOX_UA_FILE, errno);
    }

    state->browser_mem_guard_mb = BROWSER_MEM_GUARD_DEFAULT_MB;
    if (read_config_text(MEM_GUARD_FILE, SANDBOX_MEM_GUARD_FILE, buffer, sizeof(buffer), &source_path)) {
        char *end = NULL;
        long parsed = strtol(buffer, &end, 10);

        if (end != buffer && parsed >= 0 && parsed <= 2048) {
            state->browser_mem_guard_mb = (int)parsed;
            if (state->browser_mem_guard_mb > 0 &&
                    state->browser_mem_guard_mb < BROWSER_MEM_GUARD_MIN_MB) {
                app_log("GATE7_MEM_GUARD_CLAMP raw=%ld min_mb=%d",
                        parsed, BROWSER_MEM_GUARD_MIN_MB);
                state->browser_mem_guard_mb = BROWSER_MEM_GUARD_MIN_MB;
            }
        }
        app_log("GATE7_MEM_GUARD_CONFIG source=%s raw=%s guard_mb=%d",
                source_path ? source_path : "(unknown)",
                buffer,
                state->browser_mem_guard_mb);
    } else {
        app_log("GATE7_MEM_GUARD_CONFIG source=default guard_mb=%d missing=%s,%s errno=%d",
                state->browser_mem_guard_mb, MEM_GUARD_FILE, SANDBOX_MEM_GUARD_FILE, errno);
    }

    /* b52: default observe-only. With the GPU fence keeping GL clean and
     * crash-parking keeping the phone alive, the watchdog's remaining job is
     * telemetry: the b51 endurance run proved it kills healthy sessions
     * (naver post-load growth ~180MB real, well under what the same phone
     * survives). drain-policy.txt: observe|suspend|terminate. */
    state->browser_drain_policy_terminate = false;
    state->browser_drain_policy_suspend = false;
    if (read_config_text(LOG_DIR "/drain-policy.txt", "data/drain-policy.txt",
                buffer, sizeof(buffer), &source_path)) {
        state->browser_drain_policy_terminate =
                strcasecmp(buffer, "terminate") == 0;
        state->browser_drain_policy_suspend =
                strcasecmp(buffer, "suspend") == 0;
    }
    app_log("GATE9_DRAIN_POLICY terminate=%d suspend=%d (default observe-only)",
            state->browser_drain_policy_terminate ? 1 : 0,
            state->browser_drain_policy_suspend ? 1 : 0);

    state->browser_auto_recover = false;
    if (read_config_text(LOG_DIR "/auto-recover.txt", "data/auto-recover.txt",
                buffer, sizeof(buffer), &source_path)) {
        state->browser_auto_recover = strcasecmp(buffer, "on") == 0;
    }
    app_log("GATE9_AUTO_RECOVER enabled=%d", state->browser_auto_recover ? 1 : 0);
}

static void browser_set_bool_setting(void *settings,
        WebKitSettingsSetBoolFn setter,
        const char *name,
        int enabled)
{
    if (!setter) {
        app_log("GATE5_SETTING_UNAVAILABLE name=%s requested=%d", name, enabled);
        return;
    }

    setter(settings, enabled);
    app_log("GATE5_SETTING name=%s enabled=%d", name, enabled);
}

static void browser_apply_profile(app_state_t *state, int profile)
{
    int width = browser_profile_size(profile);
    int height = browser_profile_height(profile);

    if (state->browser_screen_magnify_pct > 100)
        browser_reset_screen_magnifier(state, "profile-change");

    if (profile < 0 || profile > 2) {
        profile = 0;
        width = browser_profile_size(profile);
        height = browser_profile_height(profile);
    }

    state->browser_profile = profile;
    state->browser_view_width = width;
    state->browser_view_height = height;
    state->browser_screen_magnify_pct = 100;
    state->browser_screen_source_x = 0;
    state->browser_screen_source_y = 0;
    state->browser_screen_source_width = width;
    state->browser_screen_source_height = height;

    if (g_wpe_view_backend && g_wpe_view_backend_dispatch_set_size_fn) {
        g_wpe_view_backend_dispatch_set_size_fn(g_wpe_view_backend,
                (uint32_t)state->browser_view_width,
                (uint32_t)state->browser_view_height);
        app_log("GATE5_PROFILE_APPLIED profile=%d size=%dx%d",
                profile, state->browser_view_width, state->browser_view_height);
    } else {
        app_log("GATE5_PROFILE_DEFERRED profile=%d size=%dx%d backend=%p dispatch=%p",
                profile,
                state->browser_view_width,
                state->browser_view_height,
                g_wpe_view_backend,
                (void *)g_wpe_view_backend_dispatch_set_size_fn);
    }
}

static void browser_apply_mobile_user_agent(void)
{
    void *settings = NULL;
    int javascript_enabled;
    int trim_heavy_features;
    const char *user_agent = g_state.browser_ua[0] ? g_state.browser_ua : BROWSER_MOBILE_UA;

    if (!g_webkit_view || !g_webkit_web_view_get_settings_fn) {
        app_log("GATE5_SETTINGS_DEFERRED view=%p get_settings=%p set_user_agent=%p set_js=%p",
                g_webkit_view,
                (void *)g_webkit_web_view_get_settings_fn,
                (void *)g_webkit_settings_set_user_agent_fn,
                (void *)g_webkit_settings_set_enable_javascript_fn);
        return;
    }

    settings = g_webkit_web_view_get_settings_fn(g_webkit_view);
    if (!settings) {
        app_log("GATE5_SETTINGS_FAIL webkit_web_view_get_settings returned NULL");
        return;
    }

    if (g_browser_use_webkit_default_ua) {
        app_log("GATE5_UA_OK mode=%s user_agent=webkit-default override=0",
                browser_mode_name(g_state.browser_mode));
    } else if (g_webkit_settings_set_user_agent_fn) {
        g_webkit_settings_set_user_agent_fn(settings, user_agent);
        app_log("GATE5_UA_OK mode=%s user_agent=%s",
                browser_mode_name(g_state.browser_mode), user_agent);
    } else {
        app_log("GATE5_UA_UNAVAILABLE");
    }

    javascript_enabled = g_state.browser_mode != BROWSER_MODE_SAFE_JS_OFF;
    trim_heavy_features = g_state.browser_mode != BROWSER_MODE_FULL_JS;

    browser_set_bool_setting(settings, g_webkit_settings_set_enable_javascript_fn,
            "enable-javascript", javascript_enabled);
    browser_set_bool_setting(settings,
            g_webkit_settings_set_javascript_can_open_windows_automatically_fn,
            "javascript-can-open-windows-automatically", 0);
    browser_set_bool_setting(settings, g_webkit_settings_set_enable_developer_extras_fn,
            "enable-developer-extras", 0);
    browser_set_bool_setting(settings,
            g_webkit_settings_set_enable_write_console_messages_to_stdout_fn,
            "enable-write-console-messages-to-stdout", 0);

    if (trim_heavy_features) {
        browser_set_bool_setting(settings, g_webkit_settings_set_enable_webgl_fn,
                "enable-webgl", 0);
        browser_set_bool_setting(settings, g_webkit_settings_set_enable_webaudio_fn,
                "enable-webaudio", 0);
        browser_set_bool_setting(settings, g_webkit_settings_set_enable_media_stream_fn,
                "enable-media-stream", 0);
        browser_set_bool_setting(settings, g_webkit_settings_set_enable_mediasource_fn,
                "enable-mediasource", 0);
        browser_set_bool_setting(settings, g_webkit_settings_set_enable_accelerated_2d_canvas_fn,
                "enable-accelerated-2d-canvas", 0);
        browser_set_bool_setting(settings, g_webkit_settings_set_enable_html5_database_fn,
                "enable-html5-database", 0);
        browser_set_bool_setting(settings, g_webkit_settings_set_enable_offline_web_application_cache_fn,
                "enable-offline-web-application-cache", 0);
        {
            /* b65: page-cache.txt=on re-enables the back/forward cache in
             * compat mode — instant back navigation at the cost of
             * WebProcess RAM. Safer than flipping to full-js, which would
             * also open WebGL (the Adreno 2xx EGL-sync crash path). */
            char pc_buf[8];
            const char *pc_src = NULL;
            bool page_cache_on = true;

            if (read_config_text(LOG_DIR "/page-cache.txt", "data/page-cache.txt",
                        pc_buf, sizeof(pc_buf), &pc_src))
                page_cache_on = browser_text_is_true(pc_buf);
            browser_set_bool_setting(settings, g_webkit_settings_set_enable_page_cache_fn,
                    "enable-page-cache", page_cache_on ? 1 : 0);
        }
        if (g_state.browser_mode == BROWSER_MODE_SAFE_JS_OFF) {
            browser_set_bool_setting(settings, g_webkit_settings_set_enable_html5_local_storage_fn,
                    "enable-html5-local-storage", 0);
        }
    }

    app_log("GATE5_SETTINGS_APPLIED mode=%s javascript=%d heavy_features=%s ua=%s",
            browser_mode_name(g_state.browser_mode),
            javascript_enabled,
            trim_heavy_features ? "trimmed" : "full",
            g_browser_use_webkit_default_ua ? "webkit-default" : user_agent);
}

static bool ascii_contains_case_insensitive(const char *text, const char *needle)
{
    size_t needle_length;

    if (!text || !needle || !needle[0]) {
        return false;
    }

    needle_length = strlen(needle);
    while (*text) {
        if (strncasecmp(text, needle, needle_length) == 0) {
            return true;
        }
        text++;
    }

    return false;
}

static bool browser_url_prefers_safe_mode(const char *url)
{
    (void)url;
    return false;
}

static bool browser_url_prefers_legacy_ua(const char *url)
{
    (void)url;
    return false;
}

static bool browser_heavy_js_allowed(void);

static void browser_apply_site_mode_for_url(app_state_t *state, const char *url)
{
    browser_mode_t desired_mode;
    bool force_safe_mode;
    bool site_ua_changed = false;

    if (!state) {
        return;
    }

    if (browser_url_prefers_legacy_ua(url) && !state->browser_ua_configured) {
        snprintf(state->browser_ua, sizeof(state->browser_ua), "%s",
                BROWSER_LEGACY_BB10_UA);
        site_ua_changed = true;
        app_log("GATE6_SITE_UA url=%s ua=legacy-bb10 reason=known-heavy-site",
                url && url[0] ? url : "(empty)");
    }

    force_safe_mode = browser_url_prefers_safe_mode(url) &&
        !browser_heavy_js_allowed();
    if (!force_safe_mode && state->browser_mode_configured) {
        if (site_ua_changed) {
            browser_apply_mobile_user_agent();
        }
        return;
    }

    desired_mode = force_safe_mode ?
        BROWSER_MODE_SAFE_JS_OFF : BROWSER_MODE_COMPAT_JS;
    if (state->browser_mode == desired_mode) {
        app_log("GATE6_SITE_MODE_KEEP url=%s mode=%s reason=%s",
                url && url[0] ? url : "(empty)",
                browser_mode_name(state->browser_mode),
                force_safe_mode ? "known-heavy-site-reboot-guard" :
                "auto-js-compatible");
        if (site_ua_changed) {
            browser_apply_mobile_user_agent();
        }
        return;
    }

    state->browser_mode = desired_mode;
    state->browser_auto_safe_attempted = false;
    app_log("GATE5_SITE_MODE url=%s mode=%s reason=%s",
            url && url[0] ? url : "(empty)",
            browser_mode_name(state->browser_mode),
            force_safe_mode ? "known-heavy-site-reboot-guard" :
            desired_mode == BROWSER_MODE_SAFE_JS_OFF ?
            "explicit-safe-domain" : "auto-js-compatible");
    browser_apply_mobile_user_agent();
}

static void browser_normalize_url(const char *input, char *output, size_t output_size)
{
    const char *start = input;
    const char *end;
    size_t length;

    if (!output || output_size == 0) {
        return;
    }
    output[0] = '\0';

    if (!input) {
        snprintf(output, output_size, "%s", BROWSER_DEFAULT_URL);
        return;
    }

    while (*start == ' ' || *start == '\t' || *start == '\r' || *start == '\n') {
        start++;
    }

    end = start + strlen(start);
    while (end > start && (end[-1] == ' ' || end[-1] == '\t' ||
                end[-1] == '\r' || end[-1] == '\n')) {
        end--;
    }

    length = (size_t)(end - start);
    if (length == 0) {
        snprintf(output, output_size, "%s", BROWSER_DEFAULT_URL);
        return;
    }

    if (length + 1 >= output_size) {
        length = output_size - 1;
    }

    if (strstr(start, "://") || strncmp(start, "about:", 6) == 0 ||
            strncmp(start, "file:", 5) == 0) {
        memcpy(output, start, length);
        output[length] = '\0';
    } else {
        snprintf(output, output_size, "https://%.*s", (int)length, start);
    }
}

static void browser_start_url(char *output, size_t output_size)
{
    char raw[BROWSER_URL_LEN];
    const char *source_path = NULL;

    if (!output || output_size == 0) {
        return;
    }

    output[0] = '\0';
    raw[0] = '\0';

    if (read_config_text(START_URL_FILE, SANDBOX_START_URL_FILE, raw, sizeof(raw), &source_path)) {
        browser_normalize_url(raw, output, output_size);
        app_log("BROWSER_START_URL source=%s raw=%s normalized=%s",
                source_path ? source_path : "(unknown)", raw, output);
        return;
    }

    app_log("BROWSER_START_URL_DEFAULT missing=%s,%s errno=%d",
            START_URL_FILE, SANDBOX_START_URL_FILE, errno);
    browser_normalize_url(BROWSER_DEFAULT_URL, output, output_size);
    app_log("BROWSER_START_URL source=default normalized=%s", output);
}

static bool browser_text_is_true(const char *text)
{
    return text && (strcasecmp(text, "1") == 0 ||
            strcasecmp(text, "true") == 0 ||
            strcasecmp(text, "yes") == 0 ||
            strcasecmp(text, "on") == 0 ||
            strcasecmp(text, "auto") == 0);
}

static bool browser_heavy_js_allowed(void)
{
    char buffer[64];
    const char *source_path = NULL;

    if (!read_config_text(ALLOW_HEAVY_JS_FILE, SANDBOX_ALLOW_HEAVY_JS_FILE,
                buffer, sizeof(buffer), &source_path)) {
        return false;
    }

    app_log("GATE6_HEAVY_JS_CONFIG source=%s raw=%s enabled=%d",
            source_path ? source_path : "(unknown)",
            buffer,
            browser_text_is_true(buffer) ? 1 : 0);
    return browser_text_is_true(buffer);
}

static bool browser_url_is_remote(const char *url)
{
    return url && (strncasecmp(url, "http://", 7) == 0 ||
            strncasecmp(url, "https://", 8) == 0);
}

static bool browser_auto_remote_load_enabled(void)
{
    char buffer[64];
    const char *source_path = NULL;

    if (!read_config_text(AUTO_REMOTE_FILE, SANDBOX_AUTO_REMOTE_FILE,
                buffer, sizeof(buffer), &source_path)) {
        app_log("GATE6_REMOTE_AUTOSTART_CONFIG source=default enabled=0 missing=%s,%s errno=%d",
                AUTO_REMOTE_FILE, SANDBOX_AUTO_REMOTE_FILE, errno);
        return false;
    }

    app_log("GATE6_REMOTE_AUTOSTART_CONFIG source=%s raw=%s enabled=%d",
            source_path ? source_path : "(unknown)",
            buffer,
            browser_text_is_true(buffer) ? 1 : 0);
    return browser_text_is_true(buffer);
}

static bool browser_remote_dom_probe_enabled(void)
{
    char buffer[64];
    const char *source_path = NULL;

    if (!read_config_text(DOM_PROBE_FILE, SANDBOX_DOM_PROBE_FILE,
                buffer, sizeof(buffer), &source_path)) {
        return false;
    }

    app_log("GATE6_DOM_PROBE_CONFIG source=%s raw=%s enabled=%d",
            source_path ? source_path : "(unknown)",
            buffer,
            browser_text_is_true(buffer) ? 1 : 0);
    return browser_text_is_true(buffer);
}

static void browser_load_url(app_state_t *state, const char *input)
{
    char normalized[BROWSER_URL_LEN];
    bool was_parked;

    browser_normalize_url(input, normalized, sizeof(normalized));
    browser_apply_site_mode_for_url(state, normalized);
    snprintf(state->browser_url, sizeof(state->browser_url), "%s", normalized);
    snprintf(state->browser_committed_url, sizeof(state->browser_committed_url), "%s", normalized);
    snprintf(state->browser_title, sizeof(state->browser_title), "Loading");
    state->browser_auto_safe_attempted = false;

    if (!state->browser_ready || !g_webkit_view || !g_webkit_web_view_load_uri_fn) {
        set_browser_status(state, "Load deferred: view not ready");
        app_log("GATE5_LOAD_DEFERRED ready=%d view=%p load_uri=%p url=%s",
                state->browser_ready ? 1 : 0,
                g_webkit_view,
                (void *)g_webkit_web_view_load_uri_fn,
                normalized);
        return;
    }

    was_parked = state->browser_engine_parked;
    state->browser_engine_parked = false;
    if (was_parked) {
        g_loading_cover_visible = true;
        g_loading_cover_retired = false;
        g_loading_cover_started_ms = now_ms();
        g_loading_cover_generation++;
        g_native_overlay_dirty = true;
        app_log("GATE9_ENGINE_RESTART_REQUEST source=load-url");
    }

    state->browser_loads++;
    state->browser_load_started_ms = now_ms();
    state->browser_load_in_progress = true;
    state->browser_load_progress_pct = 5;
    state->browser_last_progress_refresh_ms = 0;
    state->browser_load_timed_out = false;
    state->browser_load_committed = false;
    state->browser_dom_probes = 0;
    state->browser_last_dom_probe_ms = 0;
    set_browser_status(state, "Loading %s", normalized);
    app_log("GATE5_LOAD_URL url=%s load_count=%u", normalized, state->browser_loads);
    g_webkit_web_view_load_uri_fn(g_webkit_view, normalized);
}

static void browser_reload(app_state_t *state)
{
    if (g_webkit_view && g_webkit_web_view_reload_fn) {
        if (state->browser_engine_parked) {
            state->browser_engine_parked = false;
            g_loading_cover_visible = true;
            g_loading_cover_retired = false;
            g_loading_cover_started_ms = now_ms();
            g_loading_cover_generation++;
            g_native_overlay_dirty = true;
            app_log("GATE9_ENGINE_RESTART_REQUEST source=reload");
        }
        set_browser_status(state, "Reload");
        app_log("GATE5_RELOAD");
        g_webkit_web_view_reload_fn(g_webkit_view);
    } else {
        set_browser_status(state, "Reload unavailable");
        app_log("GATE5_RELOAD_UNAVAILABLE view=%p reload=%p",
                g_webkit_view, (void *)g_webkit_web_view_reload_fn);
    }
}

static void browser_go_back(app_state_t *state)
{
    if (g_webkit_view && g_webkit_web_view_go_back_fn &&
            (!g_webkit_web_view_can_go_back_fn || g_webkit_web_view_can_go_back_fn(g_webkit_view))) {
        set_browser_status(state, "Back");
        app_log("GATE5_BACK");
        g_webkit_web_view_go_back_fn(g_webkit_view);
    } else {
        set_browser_status(state, "Back unavailable");
        app_log("GATE5_BACK_UNAVAILABLE view=%p back=%p can_back=%p",
                g_webkit_view,
                (void *)g_webkit_web_view_go_back_fn,
                (void *)g_webkit_web_view_can_go_back_fn);
    }
}

static void browser_go_forward(app_state_t *state)
{
    if (g_webkit_view && g_webkit_web_view_go_forward_fn &&
            (!g_webkit_web_view_can_go_forward_fn || g_webkit_web_view_can_go_forward_fn(g_webkit_view))) {
        set_browser_status(state, "Forward");
        app_log("GATE5_FORWARD");
        g_webkit_web_view_go_forward_fn(g_webkit_view);
    } else {
        set_browser_status(state, "Forward unavailable");
        app_log("GATE5_FORWARD_UNAVAILABLE view=%p forward=%p can_forward=%p",
                g_webkit_view,
                (void *)g_webkit_web_view_go_forward_fn,
                (void *)g_webkit_web_view_can_go_forward_fn);
    }
}

static void browser_pump_briefly(const char *reason, unsigned loops)
{
    unsigned i;

    for (i = 0; i < loops; ++i) {
        pump_glib_main_context(reason, 2);
        usleep(10000);
    }
}

static void browser_run_gate5_product_smoke(app_state_t *state)
{
    const char *target_url = state->browser_committed_url[0] ?
        state->browser_committed_url : BROWSER_DEFAULT_URL;

    app_log("GATE5_PRODUCT_LOAD_START");

    if (browser_url_is_remote(target_url) && !browser_auto_remote_load_enabled()) {
        snprintf(state->browser_url, sizeof(state->browser_url), "%s", target_url);
        snprintf(state->browser_title, sizeof(state->browser_title), "Remote paused");
        set_browser_status(state, "Remote autoload paused");
        app_log("GATE6_REMOTE_AUTOSTART_BLOCKED url=%s reason=device-reboot-guard enable_with=%s",
                target_url,
                SANDBOX_AUTO_REMOTE_FILE);
        return;
    }

    browser_load_url(state, target_url);
    browser_pump_briefly("gate5-load-url", 20);

    app_log("GATE5_PRODUCT_LOAD_QUEUED url=%s profile=%dx%d loads=%u timeout_ms=%d",
            state->browser_committed_url,
            state->browser_view_width,
            state->browser_view_height,
            state->browser_loads,
            BROWSER_LOAD_TIMEOUT_MS);
}

static void browser_start_gate5(app_state_t *state)
{
    if (!state->wpe_smoke_ok || !g_webkit_view || !g_webkit_web_view_load_uri_fn) {
        app_log("GATE5_NOT_READY wpe_ok=%d view=%p load_uri=%p",
                state->wpe_smoke_ok ? 1 : 0,
                g_webkit_view,
                (void *)g_webkit_web_view_load_uri_fn);
        return;
    }

    state->gate = PORT_GATE_PRODUCT;
    state->browser_ready = true;
    state->url_editing = false;
    state->browser_naver_fallback_attempted = false;
    state->browser_auto_safe_attempted = false;
    browser_load_config(state);
    browser_start_url(state->browser_committed_url, sizeof(state->browser_committed_url));
    browser_apply_site_mode_for_url(state, state->browser_committed_url);
    snprintf(state->browser_url, sizeof(state->browser_url), "%s", state->browser_committed_url);
    snprintf(state->browser_title, sizeof(state->browser_title), "Loading");
    browser_apply_profile(state, 0);
    browser_apply_mobile_user_agent();
    /* b87: Berry-style device scale provides density; do not multiply it by
     * the old page zoom. */
    if (g_webkit_view && g_webkit_web_view_set_zoom_level_fn) {
        char zoom_buf[16];
        const char *zoom_source = NULL;
        int zoom_pct = 150;
        if (read_config_text(LOG_DIR "/zoom-level.txt", "data/zoom-level.txt",
                    zoom_buf, sizeof(zoom_buf), &zoom_source)) {
            char *zend = NULL;
            long zparsed = strtol(zoom_buf, &zend, 10);
            if (zend != zoom_buf && zparsed >= 50 && zparsed <= 300) {
                zoom_pct = (int)zparsed;
            }
        }
        if (zoom_pct != 100) {
            g_webkit_web_view_set_zoom_level_fn(g_webkit_view, (double)zoom_pct / 100.0);
        }
        g_browser_zoom_pct = zoom_pct;
        app_log("GATE5_ZOOM_LEVEL pct=%d", zoom_pct);
    }
    g_browser_dom_debug_enabled = browser_remote_dom_probe_enabled();
    set_browser_status(state, "Ready");
    app_log("GATE5_READY url=%s profile=%dx%d cache_model=%d/%s",
            state->browser_committed_url,
            state->browser_view_width,
            state->browser_view_height,
            g_browser_cache_model,
            browser_cache_model_name(g_browser_cache_model));
    browser_run_gate5_product_smoke(state);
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

/* WPE API 2.0 removed the deprecated run_javascript/JavaScriptResult wrapper
 * but kept the same asynchronous GLib shape under evaluate_javascript, which
 * returns a JSCValue directly. Adapt that API to the existing app callbacks so
 * FCP, language, input and lightweight diagnostics work on both API lines. */
static void browser_evaluate_javascript_adapter(void *view, const char *script,
        void *cancellable, GAsyncReadyCallbackCompatFn callback, void *user_data)
{
    if (!g_webkit_web_view_evaluate_javascript_fn)
        return;
    g_webkit_web_view_evaluate_javascript_fn(view, script, -1,
            NULL, NULL, cancellable, callback, user_data);
}

static void *browser_evaluate_javascript_finish_adapter(void *view,
        void *result, void **error)
{
    if (!g_webkit_web_view_evaluate_javascript_finish_fn)
        return NULL;
    return g_webkit_web_view_evaluate_javascript_finish_fn(view, result, error);
}

static void *browser_evaluate_javascript_value_adapter(void *result)
{
    return result;
}

static void browser_evaluate_javascript_unref_adapter(void *result)
{
    if (result)
        g_object_unref(result);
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

static void *bb10_wpe_view_backend_create(void *data, struct wpe_view_backend *backend)
{
    (void)backend;
    return data;
}

static void bb10_wpe_view_backend_destroy(void *data)
{
    (void)data;
}

static void bb10_wpe_view_backend_initialize(void *data)
{
    wpe_html_smoke_state_t *smoke = (wpe_html_smoke_state_t *)data;
    app_log("wpe html backend initialize data=%p fd=%d size=%ux%u",
            data,
            smoke ? smoke->renderer_fd : -1,
            smoke ? smoke->width : 0,
            smoke ? smoke->height : 0);
}

static int bb10_wpe_view_backend_get_renderer_host_fd(void *data)
{
    wpe_html_smoke_state_t *smoke = (wpe_html_smoke_state_t *)data;
    int fd = -1;

    if (smoke && smoke->renderer_fd >= 0) {
        app_log("wpe html backend get_renderer_host_fd existing fd=%d", smoke->renderer_fd);
        return smoke->renderer_fd;
    }

    if (g_wpe_renderer_host_create_client_fn) {
        fd = g_wpe_renderer_host_create_client_fn();
        app_log("wpe html backend get_renderer_host_fd created fd=%d", fd);
        if (smoke) {
            smoke->renderer_fd = fd;
        }
        if (fd >= 0 &&
                g_wpe_renderer_backend_egl_create_fn &&
                g_wpe_renderer_backend_egl_target_create_fn &&
                g_wpe_renderer_backend_egl_target_initialize_fn &&
                !g_wpe_renderer_backend &&
                !g_wpe_renderer_target) {
            g_wpe_renderer_backend = g_wpe_renderer_backend_egl_create_fn(fd);
            g_wpe_renderer_target = g_wpe_renderer_backend_egl_target_create_fn(fd);
            app_log("wpe html renderer objects backend=%p target=%p",
                    g_wpe_renderer_backend, g_wpe_renderer_target);
            if (g_wpe_renderer_backend && g_wpe_renderer_target) {
                g_wpe_renderer_backend_egl_target_initialize_fn(g_wpe_renderer_target,
                        g_wpe_renderer_backend,
                        smoke ? smoke->width : 0,
                        smoke ? smoke->height : 0);
                app_log("wpe html renderer initialized display=%p window=%p",
                        g_wpe_renderer_backend_egl_get_native_display_fn ?
                            (void *)g_wpe_renderer_backend_egl_get_native_display_fn(g_wpe_renderer_backend) : NULL,
                        g_wpe_renderer_backend_egl_target_get_native_window_fn ?
                            (void *)g_wpe_renderer_backend_egl_target_get_native_window_fn(g_wpe_renderer_target) : NULL);
            }
        }
        return fd;
    }

    fd = smoke ? smoke->renderer_fd : -1;
    app_log("wpe html backend get_renderer_host_fd fallback fd=%d", fd);
    return fd;
}

static struct wpe_view_backend_interface g_bb10_wpe_view_backend_interface = {
    bb10_wpe_view_backend_create,
    bb10_wpe_view_backend_destroy,
    bb10_wpe_view_backend_initialize,
    bb10_wpe_view_backend_get_renderer_host_fd,
    0,
    0,
    0,
    0
};

static void ensure_glib_iteration_symbol(void)
{
    char error[256];

    if (g_main_context_iteration_fn && g_g_free_fn) {
        return;
    }

    if (!g_glib_handle) {
        g_glib_handle = dlopen("libglib-2.0.so.0", RTLD_NOW | RTLD_GLOBAL);
        if (!g_glib_handle) {
            app_log("glib dlopen failed error=%s", dlerror());
            return;
        }
    }

    if (!g_main_context_iteration_fn) {
        if (!resolve_jsc_symbol(g_glib_handle, "g_main_context_iteration",
                    (void **)&g_main_context_iteration_fn, error, sizeof(error))) {
            app_log("glib symbol failed %s", error);
            return;
        }
        app_log("glib symbol ok g_main_context_iteration=%p", (void *)g_main_context_iteration_fn);
    }

    if (!g_g_free_fn) {
        if (resolve_jsc_symbol(g_glib_handle, "g_free",
                    (void **)&g_g_free_fn, error, sizeof(error))) {
            app_log("glib symbol ok g_free=%p", (void *)g_g_free_fn);
        } else {
            app_log("glib optional symbol missing %s", error);
        }
    }
}

static void pump_glib_main_context(const char *reason, unsigned passes)
{
    static long long last_activity_log_ms;
    static unsigned summary_calls;
    static unsigned long long summary_events;
    unsigned i;
    unsigned pumped = 0;

    if (!g_main_context_iteration_fn) {
        return;
    }

    for (i = 0; i < passes; i++) {
        unsigned guard = 0;
        while (g_main_context_iteration_fn(NULL, 0)) {
            pumped++;
            guard++;
            if (guard >= 64) {
                break;
            }
        }
    }

    if (pumped > 0) {
        long long now = now_ms();
        summary_calls++;
        summary_events += pumped;
        if (last_activity_log_ms <= 0 ||
                now - last_activity_log_ms >= GLIB_ACTIVITY_LOG_INTERVAL_MS) {
            app_log("glib main context activity reason=%s calls=%u events=%llu",
                    reason ? reason : "unknown", summary_calls, summary_events);
            last_activity_log_ms = now;
            summary_calls = 0;
            summary_events = 0;
        }
    }
}

static bool browser_refresh_title(app_state_t *state)
{
    const char *title = NULL;

    if (!state || !g_webkit_view || !g_webkit_web_view_get_title_fn) {
        return false;
    }

    title = g_webkit_web_view_get_title_fn(g_webkit_view);
    if (!title || !title[0] || strcmp(title, state->browser_title) == 0) {
        return false;
    }

    snprintf(state->browser_title, sizeof(state->browser_title), "%s", title);
    app_log("GATE5_TITLE_CHANGED title=%s", state->browser_title);
    return true;
}

static bool browser_refresh_uri(app_state_t *state, void *view)
{
    const char *uri;

    if (!state || !view || !g_webkit_web_view_get_uri_fn)
        return false;
    uri = g_webkit_web_view_get_uri_fn(view);
    if (!uri || !uri[0] || strcmp(uri, state->browser_committed_url) == 0)
        return false;

    snprintf(state->browser_committed_url, sizeof(state->browser_committed_url),
            "%s", uri);
    if (!state->url_editing) {
        snprintf(state->browser_url, sizeof(state->browser_url), "%s", uri);
    }
    g_native_overlay_dirty = true;
    app_log("GATE5_URI_CHANGED uri=%s editing=%d",
            state->browser_committed_url, state->url_editing ? 1 : 0);
    return true;
}

static void webkit_uri_changed_cb(void *view, void *parameter, void *user_data)
{
    (void)parameter;
    (void)user_data;
    if (view == g_webkit_view)
        browser_refresh_uri(&g_state, view);
}

/* b94: WebKit's estimated progress is cheap to read but can change for every
 * resource. Quantize it to 5% and poll at 200ms so the native toolbar remains
 * informative without re-swapping the full Screen overlay continuously. */
static void browser_refresh_load_progress(app_state_t *state)
{
    long long now;
    int progress;

    if (!state || !state->browser_ready || !state->browser_load_in_progress) {
        return;
    }
    now = now_ms();
    if (state->browser_last_progress_refresh_ms > 0 &&
            now - state->browser_last_progress_refresh_ms < 200) {
        return;
    }
    state->browser_last_progress_refresh_ms = now;

    progress = state->browser_load_progress_pct;
    if (g_webkit_view && g_webkit_web_view_get_estimated_load_progress_fn) {
        double estimate = g_webkit_web_view_get_estimated_load_progress_fn(g_webkit_view);
        if (estimate < 0.0) estimate = 0.0;
        if (estimate > 1.0) estimate = 1.0;
        progress = (int)(estimate * 100.0 + 0.5);
    }
    if (progress < 5) progress = 5;
    if (progress > 95) progress = 95;
    progress = ((progress + 2) / 5) * 5;

    if (progress != state->browser_load_progress_pct) {
        state->browser_load_progress_pct = progress;
        g_native_overlay_dirty = true;
        app_log("GATE5_LOAD_PROGRESS pct=%d source=%s",
                progress,
                g_webkit_web_view_get_estimated_load_progress_fn ? "webkit" : "event-fallback");
    }
}

static void browser_dom_probe_finished_cb(void *source_object, void *result, void *user_data)
{
    const char *reason = (const char *)user_data;
    g_error_compat_t *error = NULL;
    void *javascript_result = NULL;
    void *value = NULL;
    char *text = NULL;

    g_browser_dom_probe_pending = false;
    if (!reason) {
        reason = "unknown";
    }

    if (!g_webkit_web_view_run_javascript_finish_fn ||
            !g_webkit_javascript_result_get_js_value_fn ||
            !g_jsc_value_to_string_fn) {
        app_log("GATE6_DOM_DIAG_UNAVAILABLE reason=%s finish=%p get_value=%p to_string=%p",
                reason,
                (void *)g_webkit_web_view_run_javascript_finish_fn,
                (void *)g_webkit_javascript_result_get_js_value_fn,
                (void *)g_jsc_value_to_string_fn);
        return;
    }

    javascript_result = g_webkit_web_view_run_javascript_finish_fn(
            source_object, result, (void **)&error);
    if (!javascript_result) {
        app_log("GATE6_DOM_DIAG_FAIL reason=%s error_domain=%u error_code=%d message=%s",
                reason,
                error ? error->domain : 0,
                error ? error->code : 0,
                (error && error->message) ? error->message : "(null)");
        return;
    }

    value = g_webkit_javascript_result_get_js_value_fn(javascript_result);
    if (value) {
        text = g_jsc_value_to_string_fn(value);
    }

    app_log("GATE6_DOM_DIAG_OK reason=%s value=%s",
            reason,
            text && text[0] ? text : "(empty)");

    if (text && g_g_free_fn) {
        g_g_free_fn(text);
    }
    if (g_webkit_javascript_result_unref_fn) {
        g_webkit_javascript_result_unref_fn(javascript_result);
    }
}

static void browser_language_probe_finished_cb(void *source_object, void *result,
        void *user_data)
{
    g_error_compat_t *error = NULL;
    void *javascript_result = NULL;
    void *value = NULL;
    char *text = NULL;

    (void)user_data;
    if (!g_webkit_web_view_run_javascript_finish_fn ||
            !g_webkit_javascript_result_get_js_value_fn ||
            !g_jsc_value_to_string_fn) {
        return;
    }
    javascript_result = g_webkit_web_view_run_javascript_finish_fn(
            source_object, result, (void **)&error);
    if (!javascript_result) {
        app_log("GATE5_LANGUAGE_PROBE_FAIL message=%s",
                (error && error->message) ? error->message : "(null)");
        return;
    }
    value = g_webkit_javascript_result_get_js_value_fn(javascript_result);
    if (value) {
        text = g_jsc_value_to_string_fn(value);
    }
    app_log("GATE5_LANGUAGE_PROBE requested=%s actual=%s",
            g_browser_language, text && text[0] ? text : "(empty)");
    if (text && g_g_free_fn) {
        g_g_free_fn(text);
    }
    if (g_webkit_javascript_result_unref_fn) {
        g_webkit_javascript_result_unref_fn(javascript_result);
    }
}

static void browser_probe_language(void)
{
    static const char *language_js =
        "(function(){try{return String(navigator.language||'')+'|'+"
        "Array.prototype.join.call(navigator.languages||[],',');}"
        "catch(e){return 'ERR:'+String(e&&e.message||e);}})()";

    if (!g_webkit_view || !g_webkit_web_view_run_javascript_fn) {
        return;
    }
    g_webkit_web_view_run_javascript_fn(g_webkit_view, language_js, NULL,
            browser_language_probe_finished_cb, NULL);
}

static void browser_login_probe_finished_cb(void *source_object, void *result,
        void *user_data)
{
    g_error_compat_t *error = NULL;
    void *javascript_result = NULL;
    void *value = NULL;
    char *text = NULL;

    (void)user_data;
    if (!g_webkit_web_view_run_javascript_finish_fn ||
            !g_webkit_javascript_result_get_js_value_fn ||
            !g_jsc_value_to_string_fn)
        return;
    javascript_result = g_webkit_web_view_run_javascript_finish_fn(
            source_object, result, (void **)&error);
    if (!javascript_result) {
        app_log("GATE5_LOGIN_DIAG_FAIL message=%s",
                (error && error->message) ? error->message : "(null)");
        return;
    }
    value = g_webkit_javascript_result_get_js_value_fn(javascript_result);
    if (value)
        text = g_jsc_value_to_string_fn(value);
    if (text && strncmp(text, "SKIP:", 5) != 0)
        app_log("GATE5_LOGIN_DIAG %s", text);
    if (text && g_g_free_fn)
        g_g_free_fn(text);
    if (g_webkit_javascript_result_unref_fn)
        g_webkit_javascript_result_unref_fn(javascript_result);
}

/* Authentication diagnostics deliberately never read or log credentials.
 * They report only the current host, whether a password field is present,
 * its character count, cookie capability and a short visible error message
 * with email/token-like strings removed. */
static void browser_probe_login_state(void)
{
    static const char *login_js =
        "(function(){try{var h=String(location.hostname||'');"
        "if(!/(^|\\.)nid\\.naver\\.com$/i.test(h))return 'SKIP:'+h;"
        "var p=document.querySelector(\"input[type='password']\"),n=p?String(p.value||'').length:-1;"
        "var q=document.querySelectorAll(\"[role='alert'],.error_message,.login_error,#error_message,#err_common\");"
        "var e='';for(var i=0;i<q.length;i++){var s=String(q[i].innerText||q[i].textContent||'').trim();"
        "if(s&&q[i].offsetParent!==null){e=s;break;}}"
        "e=e.slice(0,180).replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+/ig,'[redacted]')"
        ".replace(/[A-Za-z0-9_-]{12,}/g,'[redacted]');"
        "return JSON.stringify({host:h,passwordField:!!p,passwordLength:n,cookieEnabled:!!navigator.cookieEnabled,error:e});"
        "}catch(x){return 'ERR:'+String(x&&x.message||x);}})()";

    if (!g_webkit_view || !g_webkit_web_view_run_javascript_fn)
        return;
    g_webkit_web_view_run_javascript_fn(g_webkit_view, login_js, NULL,
            browser_login_probe_finished_cb, NULL);
}

/* b76: log the page's own network waterfall. gapMs = time with NO request
 * in flight inside the resource span (CPU/scheduler-bound time); span ~=
 * netBusy means network-bound. top = slowest resources, s=start d=duration
 * w=wait(TTFB). This turns the "where do the seconds go" argument into
 * numbers. */
static void browser_waterfall_finished_cb(void *source_object, void *result, void *user_data)
{
    g_error_compat_t *error = NULL;
    void *javascript_result = NULL;
    void *value = NULL;
    char *text = NULL;

    if (!g_webkit_web_view_run_javascript_finish_fn ||
            !g_webkit_javascript_result_get_js_value_fn ||
            !g_jsc_value_to_string_fn) {
        return;
    }
    javascript_result = g_webkit_web_view_run_javascript_finish_fn(
            source_object, result, (void **)&error);
    if (!javascript_result) {
        app_log("GATE6_WATERFALL_FAIL reason=%s message=%s",
                user_data ? (const char *)user_data : "?",
                (error && error->message) ? error->message : "(null)");
        return;
    }
    value = g_webkit_javascript_result_get_js_value_fn(javascript_result);
    if (value) {
        text = g_jsc_value_to_string_fn(value);
    }
    app_log("GATE6_WATERFALL reason=%s %s",
            user_data ? (const char *)user_data : "?",
            text && text[0] ? text : "(empty)");
    if (text && g_g_free_fn) {
        g_g_free_fn(text);
    }
    if (g_webkit_javascript_result_unref_fn) {
        g_webkit_javascript_result_unref_fn(javascript_result);
    }
}

/* b76: lightweight resource timing is independent of the expensive DOM dump.
 * It runs once at load-finished and never serializes body text or outerHTML. */
static void browser_probe_waterfall(const char *reason)
{
    static const char *waterfall_js =
        "(function(){try{var es=performance.getEntriesByType('resource');"
        "var sorted=es.slice().sort(function(a,b){return (b.responseEnd-b.startTime)-(a.responseEnd-a.startTime);});"
        "var top=sorted.slice(0,8).map(function(e){var n=e.name.replace(/^https?:\\/\\//,'').slice(0,44);"
        "return n+'|s'+Math.round(e.startTime)+'|d'+Math.round(e.responseEnd-e.startTime)+"
        "'|w'+Math.round((e.responseStart||e.startTime)-e.startTime);});"
        "var byS=es.slice().sort(function(a,b){return a.startTime-b.startTime;});"
        "var gaps=0,lastEnd=0,transfer=0;"
        "byS.forEach(function(e){if(e.startTime>lastEnd)gaps+=e.startTime-lastEnd;"
        "if(e.responseEnd>lastEnd)lastEnd=e.responseEnd;transfer+=(e.transferSize||0);});"
        "var t=performance.timing;var nav=t.navigationStart||0;"
        "var paints=performance.getEntriesByType('paint');var fp=-1,fcp=-1;"
        "var bp=window.__bb10Perf||{};"
        "paints.forEach(function(e){if(e.name==='first-paint')fp=Math.round(e.startTime);"
        "if(e.name==='first-contentful-paint')fcp=Math.round(e.startTime);});"
        "return JSON.stringify({count:es.length,spanMs:Math.round(lastEnd),gapMs:Math.round(gaps),"
        "netBusyMs:Math.round(lastEnd-gaps),transferKB:Math.round(transfer/1024),"
        "domContentMs:t.domContentLoadedEventEnd>0?t.domContentLoadedEventEnd-nav:-1,"
        "loadEventMs:t.loadEventEnd>0?t.loadEventEnd-nav:-1,firstPaintMs:fp,firstContentfulPaintMs:fcp,"
        "eventLoopWindowMs:Math.round((bp.lastMs||0)-(bp.startMs||0)),eventLoopSamples:bp.samples||0,"
        "eventLoopDelayed:bp.delayed||0,eventLoopDelayMs:Math.round(bp.delayMs||0),"
        "eventLoopMaxDelayMs:Math.round(bp.maxDelayMs||0),eventLoopDone:bp.done||0,top:top});}"
        "catch(err){return 'ERR:'+String(err&&err.message||err);}})()";

    if (!g_webkit_view || !g_webkit_web_view_run_javascript_fn) {
        app_log("GATE6_WATERFALL_UNAVAILABLE reason=%s", reason ? reason : "?");
        return;
    }
    app_log("GATE6_WATERFALL_START reason=%s", reason ? reason : "?");
    g_webkit_web_view_run_javascript_fn(g_webkit_view,
            waterfall_js,
            NULL,
            browser_waterfall_finished_cb,
            (void *)(reason ? reason : "unknown"));
}

static void browser_probe_performance_followup(app_state_t *state)
{
    if (!state || state->browser_perf_followup_due_ms <= 0 ||
            state->browser_load_in_progress ||
            now_ms() < state->browser_perf_followup_due_ms)
        return;
    state->browser_perf_followup_due_ms = 0;
    browser_probe_waterfall("post-load-10s");
}

static void browser_loading_paint_finished_cb(void *source_object, void *result, void *user_data)
{
    g_error_compat_t *error = NULL;
    void *javascript_result = NULL;
    void *value = NULL;
    char *text = NULL;
    long fcp_ms = 0;
    unsigned int generation = (unsigned int)(uintptr_t)user_data;

    if (generation == g_loading_cover_generation) {
        g_loading_paint_probe_pending = false;
    }
    if (!g_webkit_web_view_run_javascript_finish_fn ||
            !g_webkit_javascript_result_get_js_value_fn ||
            !g_jsc_value_to_string_fn) {
        return;
    }

    javascript_result = g_webkit_web_view_run_javascript_finish_fn(
            source_object, result, (void **)&error);
    if (!javascript_result) {
        return;
    }
    value = g_webkit_javascript_result_get_js_value_fn(javascript_result);
    if (value) {
        text = g_jsc_value_to_string_fn(value);
    }
    if (text && text[0]) {
        char *end = NULL;
        fcp_ms = strtol(text, &end, 10);
        if (end == text) {
            fcp_ms = 0;
        }
    }

    if (generation == g_loading_cover_generation &&
            fcp_ms > 0 && g_loading_cover_visible) {
        g_loading_cover_visible = false;
        g_loading_cover_retired = true;
        g_native_overlay_dirty = true;
        app_log("GATE0_LOADING_COVER_HIDE reason=fcp fcp_ms=%ld cover_ms=%lld",
                fcp_ms,
                g_loading_cover_started_ms > 0 ?
                now_ms() - g_loading_cover_started_ms : -1);
    }
    if (text && g_g_free_fn) {
        g_g_free_fn(text);
    }
    if (g_webkit_javascript_result_unref_fn) {
        g_webkit_javascript_result_unref_fn(javascript_result);
    }
}

/* Polling is intentionally silent and bounded by a config knob. The callback logs only
 * the one transition that removes the cover, so it cannot create an I/O
 * storm while the page is busy. */
static void browser_probe_loading_paint(app_state_t *state)
{
    static const char *paint_js =
        "(function(){try{var p=performance.getEntriesByType('paint');"
        "for(var i=0;i<p.length;i++){if(p[i].name==='first-contentful-paint')"
        "return String(Math.round(p[i].startTime));}return '0';}catch(e){return '0';}})()";
    long long now;

    if (!state || !g_loading_cover_visible || !state->browser_ready ||
            !state->browser_load_committed ||
            !g_webkit_view || !g_webkit_web_view_run_javascript_fn) {
        return;
    }
    now = now_ms();
    if (g_loading_cover_started_ms > 0 && now - g_loading_cover_started_ms >= 20000) {
        g_loading_cover_visible = false;
        g_loading_cover_retired = true;
        g_native_overlay_dirty = true;
        app_log("GATE0_LOADING_COVER_HIDE reason=timeout cover_ms=%lld",
                now - g_loading_cover_started_ms);
        return;
    }
    if (g_loading_paint_probe_pending) {
        return;
    }
    if (g_loading_paint_last_probe_ms > 0 &&
            now - g_loading_paint_last_probe_ms < g_loading_paint_probe_interval_ms) {
        return;
    }
    g_loading_paint_last_probe_ms = now;
    g_loading_paint_probe_pending = true;
    g_webkit_web_view_run_javascript_fn(g_webkit_view,
            paint_js, NULL, browser_loading_paint_finished_cb,
            (void *)(uintptr_t)g_loading_cover_generation);
}

/* b52: save the full JS-rendered DOM to a file so it can be pulled to a PC
 * and opened — direct proof of what the engine actually built. */
static void browser_dom_dump_finished_cb(void *source_object, void *result, void *user_data)
{
    g_error_compat_t *error = NULL;
    void *javascript_result = NULL;
    void *value = NULL;
    char *text = NULL;

    (void)user_data;
    if (!g_webkit_web_view_run_javascript_finish_fn ||
            !g_webkit_javascript_result_get_js_value_fn ||
            !g_jsc_value_to_string_fn) {
        return;
    }

    javascript_result = g_webkit_web_view_run_javascript_finish_fn(
            source_object, result, (void **)&error);
    if (!javascript_result) {
        app_log("GATE6_DOM_DUMP_FAIL error_code=%d message=%s",
                error ? error->code : 0,
                (error && error->message) ? error->message : "(null)");
        return;
    }

    value = g_webkit_javascript_result_get_js_value_fn(javascript_result);
    if (value) {
        text = g_jsc_value_to_string_fn(value);
    }

    if (text && text[0]) {
        FILE *dump = fopen("data/logs/dom-dump.html", "w");
        if (dump) {
            size_t len = strlen(text);
            size_t written = fwrite(text, 1, len, dump);
            fclose(dump);
            app_log("GATE6_DOM_DUMP_SAVED path=data/logs/dom-dump.html bytes=%zu of %zu",
                    written, len);
        } else {
            app_log("GATE6_DOM_DUMP_FAIL fopen errno=%d", errno);
        }
    } else {
        app_log("GATE6_DOM_DUMP_FAIL reason=empty-html");
    }

    if (text && g_g_free_fn) {
        g_g_free_fn(text);
    }
    if (g_webkit_javascript_result_unref_fn) {
        g_webkit_javascript_result_unref_fn(javascript_result);
    }
}

static void browser_probe_dom(const char *reason)
{
    static const char *script =
        "(function(){"
        "var body=document.body;"
        "var text=body?(body.innerText||body.textContent||''):'';"
        "var html=document.documentElement?document.documentElement.outerHTML:'';"
        "var preview=text.replace(/\\s+/g,' ').slice(0,160);"
        "var htmlPreview=html.replace(/\\s+/g,' ').slice(0,900);"
        "return JSON.stringify({"
        "ready:document.readyState,"
        "url:location.href,"
        "title:document.title,"
        "viewport:(window.innerWidth||0)+'x'+(window.innerHeight||0),"
        "scrollHeight:document.documentElement?document.documentElement.scrollHeight:0,"
        "bodyTextLength:text.length,"
        "bodyChildren:body?body.children.length:-1,"
        "scripts:document.scripts?document.scripts.length:-1,"
        "images:document.images?document.images.length:-1,"
        "links:document.links?document.links.length:-1,"
        "stylesheets:document.styleSheets?document.styleSheets.length:-1,"
        "performanceEntries:(window.performance&&performance.getEntriesByType)?performance.getEntriesByType('resource').length:-1,"
        "htmlLength:html.length,"
        "preview:preview,"
        "htmlPreview:htmlPreview"
        "});"
        "})();";

    if (!reason) {
        reason = "unknown";
    }

    if (g_state.browser_mode == BROWSER_MODE_SAFE_JS_OFF) {
        app_log("GATE6_DOM_DIAG_SKIPPED reason=%s mode=%s",
                reason,
                browser_mode_name(g_state.browser_mode));
        return;
    }

    if (browser_url_is_remote(g_state.browser_committed_url) &&
            !browser_remote_dom_probe_enabled()) {
        app_log("GATE6_DOM_DIAG_REMOTE_SKIPPED reason=%s url=%s enable_with=%s",
                reason,
                g_state.browser_committed_url[0] ?
                g_state.browser_committed_url : "(unknown)",
                SANDBOX_DOM_PROBE_FILE);
        return;
    }

    if (!g_webkit_view || !g_webkit_web_view_run_javascript_fn) {
        app_log("GATE6_DOM_DIAG_UNAVAILABLE reason=%s view=%p run_javascript=%p",
                reason,
                g_webkit_view,
                (void *)g_webkit_web_view_run_javascript_fn);
        return;
    }

    if (g_browser_dom_probe_pending) {
        app_log("GATE6_DOM_DIAG_SKIPPED reason=%s pending=1", reason);
        return;
    }

    snprintf(g_browser_dom_probe_reason, sizeof(g_browser_dom_probe_reason), "%s", reason);
    g_browser_dom_probe_pending = true;
    app_log("GATE6_DOM_DIAG_START reason=%s mode=%s url=%s title=%s",
            g_browser_dom_probe_reason,
            browser_mode_name(g_state.browser_mode),
            g_state.browser_committed_url[0] ? g_state.browser_committed_url : "(unknown)",
            g_state.browser_title[0] ? g_state.browser_title : "(null)");
    g_webkit_web_view_run_javascript_fn(g_webkit_view,
            script,
            NULL,
            browser_dom_probe_finished_cb,
            g_browser_dom_probe_reason);

    /* b52: alongside the diag, capture the full rendered DOM to a file
     * (load-finished and later probes only, so the page had time to build).
     * b53: also on the post-load probes, so hydration progress is visible
     * (naver's load-finished DOM is skeleton-only, 201 chars of body text;
     * the feed fills in afterwards - or doesn't, which is the question). */
    if (strcmp(reason, "load-finished") == 0 ||
            strncmp(reason, "progress-3", 10) == 0 ||
            strncmp(reason, "post-load", 9) == 0) {
        g_webkit_web_view_run_javascript_fn(g_webkit_view,
                "document.documentElement?document.documentElement.outerHTML:''",
                NULL,
                browser_dom_dump_finished_cb,
                NULL);
    }
}

/* b53: probe (and dump) the DOM again after the load settles, to measure
 * whether naver's lazy hydration actually runs on this engine. */
static void browser_probe_dom_post_load(app_state_t *state)
{
    long long now;
    long long since_finish;

    if (!state || !state->browser_ready ||
            state->browser_load_in_progress ||
            state->browser_last_load_finish_ms <= 0 ||
            state->browser_post_load_probes >= 3) {
        return;
    }

    now = now_ms();
    since_finish = now - state->browser_last_load_finish_ms;
    if (since_finish < (state->browser_post_load_probes + 1) * 45000) {
        return;
    }

    state->browser_post_load_probes++;
    {
        char reason[48];
        snprintf(reason, sizeof(reason), "post-load-%ds",
                (int)(since_finish / 1000));
        browser_probe_dom(reason);
    }
}

static void browser_probe_dom_progress(app_state_t *state)
{
    long long elapsed;
    long long next_probe_ms;
    char reason[64];

    if (!state || !state->browser_ready || !state->browser_load_in_progress ||
            !state->browser_load_committed ||
            state->browser_mode == BROWSER_MODE_SAFE_JS_OFF ||
            state->browser_load_started_ms <= 0 ||
            state->browser_dom_probes >= BROWSER_DOM_PROBE_MAX) {
        return;
    }

    elapsed = now_ms() - state->browser_load_started_ms;
    switch (state->browser_dom_probes) {
    case 0:
        next_probe_ms = 5000;
        break;
    case 1:
        next_probe_ms = 15000;
        break;
    case 2:
        next_probe_ms = 30000;
        break;
    case 3:
        next_probe_ms = 60000;
        break;
    default:
        next_probe_ms = 120000;
        break;
    }

    if (elapsed < next_probe_ms) {
        return;
    }
    if (g_browser_dom_probe_pending) {
        app_log("GATE6_DOM_PROGRESS_WAIT pending=1 elapsed_ms=%lld probes=%u",
                elapsed, state->browser_dom_probes);
        return;
    }
    if (state->browser_last_dom_probe_ms > 0 &&
            now_ms() - state->browser_last_dom_probe_ms < 2500) {
        return;
    }

    state->browser_dom_probes++;
    state->browser_last_dom_probe_ms = now_ms();
    snprintf(reason, sizeof(reason), "progress-%u-%lldms",
            state->browser_dom_probes, elapsed);
    browser_probe_dom(reason);
}

static void browser_log_loading_heartbeat(app_state_t *state)
{
    long long now;
    long long elapsed;

    if (!state || !state->browser_ready || !state->browser_load_in_progress ||
            state->browser_load_started_ms <= 0) {
        return;
    }

    now = now_ms();
    if (state->browser_last_heartbeat_ms > 0 &&
            now - state->browser_last_heartbeat_ms < 5000) {
        return;
    }

    state->browser_last_heartbeat_ms = now;
    elapsed = now - state->browser_load_started_ms;
    app_log("GATE6_LOADING_HEARTBEAT elapsed_ms=%lld committed=%d timed_out=%d probes=%u title=%s mode=%s freemem_mb=%lld",
            elapsed,
            state->browser_load_committed ? 1 : 0,
            state->browser_load_timed_out ? 1 : 0,
            state->browser_dom_probes,
            state->browser_title[0] ? state->browser_title : "(null)",
            browser_mode_name(state->browser_mode),
            device_free_memory_mb());
}

/* b118: the large bundled general filter is the primary policy. A compile
 * store hit is given a bounded 300ms head start so the first navigation is
 * normally filtered. On a first-run store miss we compile the primary for the
 * next launch only and immediately fall back to the old small policy. This
 * avoids both an unbounded startup stall and a mid-page policy hot-swap. */
typedef enum {
    CONTENT_FILTER_ROLE_NORMAL = 0,
    CONTENT_FILTER_ROLE_PRIMARY,
    CONTENT_FILTER_ROLE_FALLBACK,
    CONTENT_FILTER_ROLE_UPDATE_COMPILE
} content_filter_role_t;

typedef struct {
    bool active;
    bool install_on_complete;
    content_filter_role_t role;
    char profile[48];
    char identifier[128];
    char rules_file[768];
    void *manager;
    void *store;
    void *file;
    long long started_ms;
    char store_path[768];
    char rules_path[768];
} content_filter_install_t;

typedef struct {
    unsigned int schema;
    unsigned long long revision;
    unsigned long long size;
    char version[64];
    char url[1024];
    char sha256[65];
    char identifier[128];
} filter_manifest_t;

static content_filter_install_t g_content_filter_installs[4];
static void *g_content_filter_manager;
static bool g_general_filter_activation_resolved;
static bool g_general_filter_activation_window_open;
static void filter_update_compile_finished(bool success);

static void filter_update_data_paths(char *directory, size_t directory_size,
        char *active_manifest, size_t active_manifest_size,
        char *active_rules, size_t active_rules_size,
        char *candidate_rules, size_t candidate_rules_size,
        char *last_check, size_t last_check_size)
{
    const char *home = getenv("HOME");
    char local_directory[768];

    snprintf(local_directory, sizeof(local_directory), "%s/data/content-filter-updates",
            (home && home[0]) ? home : ".");
    if (directory && directory_size)
        snprintf(directory, directory_size, "%s", local_directory);
    if (active_manifest && active_manifest_size)
        snprintf(active_manifest, active_manifest_size, "%s/active.ini", local_directory);
    if (active_rules && active_rules_size)
        snprintf(active_rules, active_rules_size, "%s/active.json", local_directory);
    if (candidate_rules && candidate_rules_size)
        snprintf(candidate_rules, candidate_rules_size, "%s/candidate.json", local_directory);
    if (last_check && last_check_size)
        snprintf(last_check, last_check_size, "%s/last-check.txt", local_directory);
}

static bool filter_identifier_is_valid(const char *identifier)
{
    const unsigned char *p = (const unsigned char *)identifier;
    size_t length;

    if (!identifier)
        return false;
    length = strlen(identifier);
    if (length < 1 || length >= 128)
        return false;
    for (; *p; ++p) {
        if (!isalnum(*p) && *p != '-' && *p != '_' && *p != '.')
            return false;
    }
    return true;
}

static bool filter_sha256_is_valid(const char *sha256)
{
    size_t i;

    if (!sha256 || strlen(sha256) != 64)
        return false;
    for (i = 0; i < 64; ++i) {
        if (!isxdigit((unsigned char)sha256[i]))
            return false;
    }
    return true;
}

static bool filter_https_host(const char *url, char *host, size_t host_size)
{
    const char *start;
    const char *end;
    const char *at;
    size_t length;

    if (!url || strncasecmp(url, "https://", 8) != 0 || !host || host_size < 2)
        return false;
    start = url + 8;
    end = start;
    while (*end && *end != '/' && *end != '?' && *end != '#')
        ++end;
    if (end == start)
        return false;
    at = memchr(start, '@', (size_t)(end - start));
    if (at)
        return false;
    if (*start == '[')
        return false; /* updater manifests deliberately avoid IPv6 ambiguity */
    {
        const char *colon = memchr(start, ':', (size_t)(end - start));
        if (colon)
            end = colon;
    }
    length = (size_t)(end - start);
    if (length < 1 || length >= host_size)
        return false;
    memcpy(host, start, length);
    host[length] = '\0';
    for (length = 0; host[length]; ++length)
        host[length] = (char)tolower((unsigned char)host[length]);
    return true;
}

static bool filter_manifest_load(const char *path, filter_manifest_t *manifest,
        bool require_remote_url, char *reason, size_t reason_size)
{
    GKeyFile *key_file;
    GError *error = NULL;
    gchar *version = NULL;
    gchar *url = NULL;
    gchar *sha256 = NULL;
    gchar *identifier = NULL;
    guint64 revision;
    guint64 size;
    gint schema;
    bool valid = false;

    if (!path || !manifest)
        return false;
    memset(manifest, 0, sizeof(*manifest));
    key_file = g_key_file_new();
    if (!key_file)
        return false;
    if (!g_key_file_load_from_file(key_file, path, G_KEY_FILE_NONE, &error)) {
        snprintf(reason, reason_size, "ini-load:%s",
                (error && error->message) ? error->message : "unknown");
        goto out;
    }
    schema = g_key_file_get_integer(key_file, "filter", "schema", &error);
    if (error)
        goto parse_error;
    revision = g_key_file_get_uint64(key_file, "filter", "revision", &error);
    if (error)
        goto parse_error;
    version = g_key_file_get_string(key_file, "filter", "version", &error);
    if (error)
        goto parse_error;
    url = g_key_file_get_string(key_file, "filter", "url", &error);
    if (error)
        goto parse_error;
    sha256 = g_key_file_get_string(key_file, "filter", "sha256", &error);
    if (error)
        goto parse_error;
    size = g_key_file_get_uint64(key_file, "filter", "size", &error);
    if (error)
        goto parse_error;
    identifier = g_key_file_get_string(key_file, "filter", "identifier", &error);
    if (error)
        goto parse_error;
    if (schema != 1 || revision < 1 || size < 1 ||
            size > FILTER_UPDATE_RULES_MAX_BYTES ||
            !version || !version[0] || strlen(version) >= sizeof(manifest->version) ||
            !filter_sha256_is_valid(sha256) ||
            !filter_identifier_is_valid(identifier) ||
            (require_remote_url && (!url || !url[0]))) {
        snprintf(reason, reason_size, "invalid-fields");
        goto out;
    }
    if (require_remote_url) {
        char host[256];
        if (!filter_https_host(url, host, sizeof(host))) {
            snprintf(reason, reason_size, "rules-url-not-https");
            goto out;
        }
    }
    manifest->schema = (unsigned int)schema;
    manifest->revision = (unsigned long long)revision;
    manifest->size = (unsigned long long)size;
    snprintf(manifest->version, sizeof(manifest->version), "%s", version);
    snprintf(manifest->url, sizeof(manifest->url), "%s", url ? url : "");
    snprintf(manifest->sha256, sizeof(manifest->sha256), "%s", sha256);
    snprintf(manifest->identifier, sizeof(manifest->identifier), "%s", identifier);
    valid = true;
    goto out;

parse_error:
    snprintf(reason, reason_size, "ini-field:%s",
            (error && error->message) ? error->message : "unknown");
out:
    if (error)
        g_error_free(error);
    g_free(version);
    g_free(url);
    g_free(sha256);
    g_free(identifier);
    g_key_file_unref(key_file);
    return valid;
}

static void content_filter_choose_primary(char *identifier, size_t identifier_size,
        char *rules_file, size_t rules_file_size, char *source, size_t source_size)
{
    char source_mode[24];
    const char *source_path = NULL;
    char active_manifest_path[768];
    char active_rules_path[768];
    filter_manifest_t manifest;
    struct stat st;
    char reason[160] = "not-found";
    bool force_bundled = false;

    if (read_config_text(FILTER_SOURCE_FILE, "data/filter-source.txt",
                source_mode, sizeof(source_mode), &source_path)) {
        force_bundled = strcasecmp(source_mode, "bundled") == 0;
    }
    filter_update_data_paths(NULL, 0, active_manifest_path, sizeof(active_manifest_path),
            active_rules_path, sizeof(active_rules_path), NULL, 0, NULL, 0);
    if (!force_bundled &&
            filter_manifest_load(active_manifest_path, &manifest, true,
                reason, sizeof(reason)) &&
            stat(active_rules_path, &st) == 0 &&
            (unsigned long long)st.st_size == manifest.size) {
        snprintf(identifier, identifier_size, "%s", manifest.identifier);
        snprintf(rules_file, rules_file_size, "%s", active_rules_path);
        snprintf(source, source_size, "updated-r%llu", manifest.revision);
        return;
    }
    snprintf(identifier, identifier_size, "%s", CONTENT_FILTER_IDENTIFIER);
    snprintf(rules_file, rules_file_size, "%s", CONTENT_FILTER_RULES_FILE);
    snprintf(source, source_size, "%s", force_bundled ? "bundled-forced" : "bundled");
    if (!force_bundled && access(active_manifest_path, F_OK) == 0)
        app_log("GATE6_FILTER_ACTIVE_REJECT reason=%s manifest=%s", reason,
                active_manifest_path);
    app_log("GATE6_FILTER_SOURCE mode=%s config_source=%s active=%s",
            force_bundled ? "bundled" : "auto",
            source_path ? source_path : "default-auto", source);
}

static void browser_start_content_filter(void *manager,
        content_filter_install_t *install, const char *profile,
        const char *identifier, const char *rules_file,
        content_filter_role_t role, bool install_on_complete);

static void content_filter_install_cleanup(content_filter_install_t *install)
{
    if (!install) {
        return;
    }
    if (install->file) {
        g_object_unref(install->file);
        install->file = NULL;
    }
    if (install->store) {
        g_object_unref(install->store);
        install->store = NULL;
    }
    install->active = false;
}

static void content_filter_install_complete(content_filter_install_t *install,
        void *filter, const char *source)
{
    bool success;

    if (!install) {
        return;
    }
    success = filter != NULL;
    if (filter && install->manager && install->install_on_complete &&
            ((install->role != CONTENT_FILTER_ROLE_PRIMARY &&
              install->role != CONTENT_FILTER_ROLE_FALLBACK) ||
             g_general_filter_activation_window_open)) {
        g_webkit_user_content_manager_add_filter_fn(install->manager, filter);
        app_log("GATE6_CONTENT_FILTER enabled=1 profile=%s source=%s id=%s total_ms=%lld",
                install->profile, source ? source : "unknown",
                install->identifier, now_ms() - install->started_ms);
    } else if (filter) {
        app_log("GATE6_CONTENT_FILTER_COMPILE_ONLY profile=%s source=%s id=%s total_ms=%lld",
                install->profile, source ? source : "unknown",
                install->identifier, now_ms() - install->started_ms);
    } else {
        app_log("GATE6_CONTENT_FILTER enabled=0 profile=%s reason=no-filter total_ms=%lld",
                install->profile, now_ms() - install->started_ms);
    }
    if (filter)
        g_webkit_user_content_filter_unref_fn(filter);
    if ((install->role == CONTENT_FILTER_ROLE_PRIMARY && success &&
            install->install_on_complete) ||
            install->role == CONTENT_FILTER_ROLE_FALLBACK)
        g_general_filter_activation_resolved = true;
    if (install->role == CONTENT_FILTER_ROLE_UPDATE_COMPILE)
        filter_update_compile_finished(success);
    content_filter_install_cleanup(install);
}

static void content_filter_save_finished(void *source_object, void *result,
        void *user_data)
{
    content_filter_install_t *install =
        (content_filter_install_t *)user_data;
    GError *error = NULL;
    void *filter;

    if (!install || !install->active ||
            !g_webkit_user_content_filter_store_save_from_file_finish_fn) {
        return;
    }
    filter = g_webkit_user_content_filter_store_save_from_file_finish_fn(
            source_object, result, &error);
    if (!filter) {
        app_log("GATE6_CONTENT_FILTER enabled=0 profile=%s reason=compile-failed message=%s path=%s",
                install->profile,
                (error && error->message) ? error->message : "unknown",
                install->rules_path);
    }
    if (error) {
        g_error_free(error);
    }
    content_filter_install_complete(install, filter, "json-compiled");
}

static void content_filter_start_save(content_filter_install_t *install)
{
    if (!install || !install->active) {
        return;
    }
    install->file = g_file_new_for_path_fn(install->rules_path);
    if (!install->file) {
        app_log("GATE6_CONTENT_FILTER enabled=0 profile=%s reason=rules-file-object path=%s",
                install->profile, install->rules_path);
        content_filter_install_cleanup(install);
        return;
    }
    g_webkit_user_content_filter_store_save_from_file_fn(install->store,
            install->identifier, install->file, NULL,
            content_filter_save_finished, install);
    app_log("GATE6_CONTENT_FILTER_ASYNC profile=%s stage=compile-start path=%s",
            install->profile, install->rules_path);
}

static void content_filter_load_finished(void *source_object, void *result,
        void *user_data)
{
    content_filter_install_t *install =
        (content_filter_install_t *)user_data;
    GError *error = NULL;
    void *filter;

    if (!install || !install->active ||
            !g_webkit_user_content_filter_store_load_finish_fn) {
        return;
    }
    filter = g_webkit_user_content_filter_store_load_finish_fn(
            source_object, result, &error);
    if (filter) {
        if (error) {
            g_error_free(error);
        }
        content_filter_install_complete(install, filter, "compiled-store");
        return;
    }
    app_log("GATE6_CONTENT_FILTER_ASYNC profile=%s stage=store-miss message=%s",
            install->profile,
            (error && error->message) ? error->message : "not-found");
    if (error) {
        g_error_free(error);
    }
    if (install->role == CONTENT_FILTER_ROLE_PRIMARY) {
        install->install_on_complete = false;
        content_filter_start_save(install);
        browser_start_content_filter(install->manager,
                &g_content_filter_installs[2], "general-fallback",
                CONTENT_FILTER_FALLBACK_IDENTIFIER,
                CONTENT_FILTER_FALLBACK_RULES_FILE,
                CONTENT_FILTER_ROLE_FALLBACK, true);
        return;
    }
    content_filter_start_save(install);
}

static void browser_start_content_filter(void *manager,
        content_filter_install_t *install, const char *profile,
        const char *identifier, const char *rules_file,
        content_filter_role_t role, bool install_on_complete)
{
    const char *home = getenv("HOME");
    const char *package_name = package_name_from_home(home);
    char data_path[768];
    char stores_path[768];

    if (!install || !home || !home[0]) {
        app_log("GATE6_CONTENT_FILTER enabled=0 profile=%s reason=home-unset",
                profile);
        return;
    }
    memset(install, 0, sizeof(*install));
    install->active = true;
    install->install_on_complete = install_on_complete;
    install->role = role;
    snprintf(install->profile, sizeof(install->profile), "%s", profile);
    snprintf(install->identifier, sizeof(install->identifier), "%s", identifier);
    snprintf(install->rules_file, sizeof(install->rules_file), "%s", rules_file);
    install->manager = manager;
    install->started_ms = now_ms();

    snprintf(data_path, sizeof(data_path), "%s/data", home);
    snprintf(stores_path, sizeof(stores_path), "%s/content-filters", data_path);
    snprintf(install->store_path, sizeof(install->store_path), "%s/%s",
            stores_path, profile);
    mkdir_if_needed(data_path);
    mkdir_if_needed(stores_path);
    mkdir_if_needed(install->store_path);

    if (rules_file[0] == '/') {
        snprintf(install->rules_path, sizeof(install->rules_path), "%s", rules_file);
    } else if (package_name && package_name[0]) {
        snprintf(install->rules_path, sizeof(install->rules_path),
                "/apps/%s/native/%s", package_name, rules_file);
    } else {
        snprintf(install->rules_path, sizeof(install->rules_path), "%s",
                rules_file);
    }
    install->store = g_webkit_user_content_filter_store_new_fn(
            install->store_path);
    if (!install->store) {
        app_log("GATE6_CONTENT_FILTER enabled=0 profile=%s reason=store-create-failed path=%s",
                profile, install->store_path);
        content_filter_install_cleanup(install);
        return;
    }
    /* Update candidates must always compile the downloaded JSON. A remote
     * manifest may reuse an identifier that is already present in the store;
     * loading that entry would validate the old compiled filter instead of
     * the new candidate. The filter stays compile-only and is activated on
     * the next launch after promotion. */
    if (role == CONTENT_FILTER_ROLE_UPDATE_COMPILE) {
        app_log("GATE6_CONTENT_FILTER_ASYNC profile=%s stage=compile-direct store=%s",
                profile, install->store_path);
        content_filter_start_save(install);
        return;
    }
    g_webkit_user_content_filter_store_load_fn(install->store,
            install->identifier, NULL, content_filter_load_finished, install);
    app_log("GATE6_CONTENT_FILTER_ASYNC profile=%s stage=load-start store=%s",
            profile, install->store_path);
}

static void browser_install_content_filters(void *manager)
{
    char content_buf[24];
    char webfont_buf[24];
    const char *content_source = NULL;
    const char *webfont_source = NULL;
    /* b112 fast profile: native request blocking is the only remaining
     * first-load lever large enough to matter on this CPU.  Both filters
     * remain independently reversible through shared-storage knobs. */
    bool content_enabled = true;
    bool webfont_enabled = true;
    char primary_identifier[128];
    char primary_rules[768];
    char primary_source[64];
    long long wait_started;

    if (read_config_text(LOG_DIR "/content-filter.txt",
                "data/content-filter.txt", content_buf, sizeof(content_buf),
                &content_source)) {
        content_enabled = browser_text_is_true(content_buf);
    }
    if (read_config_text(LOG_DIR "/webfont-block.txt",
                "data/webfont-block.txt", webfont_buf, sizeof(webfont_buf),
                &webfont_source)) {
        webfont_enabled = browser_text_is_true(webfont_buf);
    }
    if (!manager || !g_webkit_user_content_filter_store_new_fn ||
            !g_webkit_user_content_filter_store_load_fn ||
            !g_webkit_user_content_filter_store_load_finish_fn ||
            !g_webkit_user_content_filter_store_save_from_file_fn ||
            !g_webkit_user_content_filter_store_save_from_file_finish_fn ||
            !g_webkit_user_content_manager_add_filter_fn ||
            !g_webkit_user_content_filter_unref_fn ||
            !g_file_new_for_path_fn) {
        app_log("GATE6_CONTENT_FILTER enabled=0 reason=api-unavailable content=%d webfont=%d",
                content_enabled ? 1 : 0, webfont_enabled ? 1 : 0);
        return;
    }

    app_log("GATE6_CONTENT_FILTER_CONFIG content=%d content_source=%s webfont=%d webfont_source=%s mode=async",
            content_enabled ? 1 : 0,
            content_source ? content_source : "default-on",
            webfont_enabled ? 1 : 0,
            webfont_source ? webfont_source : "default-on");
    g_content_filter_manager = manager;
    g_general_filter_activation_resolved = !content_enabled;
    g_general_filter_activation_window_open = content_enabled;
    if (content_enabled) {
        content_filter_choose_primary(primary_identifier, sizeof(primary_identifier),
                primary_rules, sizeof(primary_rules), primary_source,
                sizeof(primary_source));
        app_log("GATE6_CONTENT_FILTER_PRIMARY source=%s id=%s rules=%s wait_budget_ms=300",
                primary_source, primary_identifier, primary_rules);
        browser_start_content_filter(manager, &g_content_filter_installs[0],
                "general-third-party", primary_identifier, primary_rules,
                CONTENT_FILTER_ROLE_PRIMARY, true);
    }
    if (webfont_enabled) {
        browser_start_content_filter(manager, &g_content_filter_installs[1],
                "webfont", WEBFONT_FILTER_IDENTIFIER,
                WEBFONT_FILTER_RULES_FILE, CONTENT_FILTER_ROLE_NORMAL, true);
    }
    wait_started = now_ms();
    while (content_enabled && !g_general_filter_activation_resolved &&
            now_ms() - wait_started < 300) {
        pump_glib_main_context("content-filter-bounded-wait", 2);
        usleep(5000);
    }
    g_general_filter_activation_window_open = false;
    app_log("GATE6_CONTENT_FILTER_BOUNDED_WAIT resolved=%d elapsed_ms=%lld budget_ms=300",
            g_general_filter_activation_resolved ? 1 : 0,
            now_ms() - wait_started);
}

typedef enum {
    FILTER_DOWNLOAD_NONE = 0,
    FILTER_DOWNLOAD_MANIFEST,
    FILTER_DOWNLOAD_RULES
} filter_download_stage_t;

typedef struct {
    bool checked_this_session;
    bool active;
    bool cancelling;
    bool download_failed;
    filter_download_stage_t stage;
    void *download;
    char manifest_url[1024];
    char manifest_host[256];
    filter_manifest_t manifest;
    char candidate_path[768];
    char download_error[256];
} filter_update_state_t;

static filter_update_state_t g_filter_update;

static bool filter_text_has_control(const char *text)
{
    const unsigned char *p = (const unsigned char *)text;

    if (!text)
        return true;
    for (; *p; ++p) {
        if (*p < 0x20 || *p == 0x7f)
            return true;
    }
    return false;
}

static bool filter_sha256_file(const char *path, char output[65])
{
    GChecksum *checksum;
    unsigned char buffer[32768];
    ssize_t got;
    int fd;

    output[0] = '\0';
    fd = open(path, O_RDONLY);
    if (fd < 0)
        return false;
    checksum = g_checksum_new(G_CHECKSUM_SHA256);
    if (!checksum) {
        close(fd);
        return false;
    }
    while ((got = read(fd, buffer, sizeof(buffer))) > 0)
        g_checksum_update(checksum, buffer, (gssize)got);
    close(fd);
    if (got < 0) {
        g_checksum_free(checksum);
        return false;
    }
    snprintf(output, 65, "%s", g_checksum_get_string(checksum));
    g_checksum_free(checksum);
    return strlen(output) == 64;
}

static bool filter_update_write_text_atomic(const char *path, const char *text)
{
    char temporary[832];
    FILE *file;

    snprintf(temporary, sizeof(temporary), "%s.tmp", path);
    file = fopen(temporary, "w");
    if (!file)
        return false;
    if (fputs(text, file) < 0 || fclose(file) != 0) {
        unlink(temporary);
        return false;
    }
    if (rename(temporary, path) != 0) {
        unlink(temporary);
        return false;
    }
    return true;
}

static void filter_update_remove_temporary_files(void)
{
    unlink(FILTER_UPDATE_MANIFEST_TMP);
    unlink(FILTER_UPDATE_RULES_TMP);
}

static void filter_update_fail(const char *reason)
{
    app_log("GATE6_FILTER_UPDATE_FAIL stage=%d reason=%s",
            (int)g_filter_update.stage, reason ? reason : "unknown");
    filter_update_remove_temporary_files();
    g_filter_update.active = false;
    g_filter_update.cancelling = false;
    g_filter_update.download = NULL;
    g_filter_update.stage = FILTER_DOWNLOAD_NONE;
}

static void filter_update_release_download(void *download)
{
    if (!download)
        return;
    if (g_filter_update.download == download)
        g_filter_update.download = NULL;
    g_object_unref(download);
}

static bool filter_update_response_is_acceptable(void *download,
        uint64_t maximum, char *reason, size_t reason_size)
{
    void *response;
    uint64_t content_length;
    unsigned int status;
    const char *uri;
    char response_host[256];

    response = g_webkit_download_get_response_fn(download);
    if (!response) {
        snprintf(reason, reason_size, "response-null");
        return false;
    }
    status = g_webkit_uri_response_get_status_code_fn(response);
    content_length = g_webkit_uri_response_get_content_length_fn(response);
    uri = g_webkit_uri_response_get_uri_fn ?
        g_webkit_uri_response_get_uri_fn(response) : NULL;
    if (status != 200) {
        snprintf(reason, reason_size, "http-status-%u", status);
        return false;
    }
    if (content_length > maximum) {
        snprintf(reason, reason_size, "content-length-%llu",
                (unsigned long long)content_length);
        return false;
    }
    if (uri && (!filter_https_host(uri, response_host, sizeof(response_host)) ||
            strcasecmp(response_host, g_filter_update.manifest_host) != 0)) {
        snprintf(reason, reason_size, "redirect-host");
        return false;
    }
    return true;
}

static int filter_download_decide_destination_cb(void *download,
        const char *suggested_filename, void *user_data)
{
    const char *destination;

    (void)suggested_filename;
    (void)user_data;
    destination = g_filter_update.stage == FILTER_DOWNLOAD_MANIFEST ?
        FILTER_UPDATE_MANIFEST_DESTINATION : FILTER_UPDATE_RULES_DESTINATION;
    g_webkit_download_set_allow_overwrite_fn(download, 1);
    g_webkit_download_set_destination_fn(download, destination);
    app_log("GATE6_FILTER_UPDATE_DOWNLOAD stage=%d destination=%s",
            (int)g_filter_update.stage, destination);
    return 1;
}

static void filter_download_received_data_cb(void *download, uint64_t data_length,
        void *user_data)
{
    uint64_t received;
    uint64_t maximum;

    (void)data_length;
    (void)user_data;
    if (!g_filter_update.active || g_filter_update.cancelling)
        return;
    maximum = g_filter_update.stage == FILTER_DOWNLOAD_MANIFEST ?
        FILTER_UPDATE_MANIFEST_MAX_BYTES : FILTER_UPDATE_RULES_MAX_BYTES;
    received = g_webkit_download_get_received_data_length_fn(download);
    if (received > maximum) {
        g_filter_update.cancelling = true;
        app_log("GATE6_FILTER_UPDATE_CANCEL stage=%d reason=received-cap received=%llu cap=%llu",
                (int)g_filter_update.stage, (unsigned long long)received,
                (unsigned long long)maximum);
        g_webkit_download_cancel_fn(download);
    }
}

static bool filter_update_start_download(filter_download_stage_t stage,
        const char *url);

static void filter_download_finished_cb(void *download, void *user_data)
{
    char reason[192] = "unknown";
    struct stat st;
    uint64_t maximum;

    (void)user_data;
    if (!g_filter_update.active) {
        filter_update_release_download(download);
        return;
    }
    if (g_filter_update.download_failed || g_filter_update.cancelling) {
        snprintf(reason, sizeof(reason), "%s",
                g_filter_update.download_error[0] ?
                g_filter_update.download_error : "cancelled");
        filter_update_release_download(download);
        filter_update_fail(reason);
        return;
    }
    maximum = g_filter_update.stage == FILTER_DOWNLOAD_MANIFEST ?
        FILTER_UPDATE_MANIFEST_MAX_BYTES : FILTER_UPDATE_RULES_MAX_BYTES;
    if (!filter_update_response_is_acceptable(download, maximum,
                reason, sizeof(reason))) {
        filter_update_release_download(download);
        filter_update_fail(reason);
        return;
    }
    if (g_filter_update.stage == FILTER_DOWNLOAD_MANIFEST) {
        char rules_host[256];
        char active_manifest_path[768];
        filter_manifest_t active_manifest;
        unsigned long long current_revision = FILTER_UPDATE_BUNDLED_REVISION;

        if (stat(FILTER_UPDATE_MANIFEST_TMP, &st) != 0 || st.st_size < 1 ||
                st.st_size > (off_t)FILTER_UPDATE_MANIFEST_MAX_BYTES) {
            filter_update_release_download(download);
            filter_update_fail("manifest-size");
            return;
        }
        if (!filter_manifest_load(FILTER_UPDATE_MANIFEST_TMP,
                    &g_filter_update.manifest, true, reason, sizeof(reason))) {
            filter_update_release_download(download);
            filter_update_fail(reason);
            return;
        }
        if (filter_text_has_control(g_filter_update.manifest.version) ||
                filter_text_has_control(g_filter_update.manifest.url)) {
            filter_update_release_download(download);
            filter_update_fail("manifest-control-character");
            return;
        }
        if (!filter_https_host(g_filter_update.manifest.url, rules_host,
                    sizeof(rules_host)) ||
                strcasecmp(rules_host, g_filter_update.manifest_host) != 0) {
            filter_update_release_download(download);
            filter_update_fail("rules-host-mismatch");
            return;
        }
        filter_update_data_paths(NULL, 0, active_manifest_path,
                sizeof(active_manifest_path), NULL, 0, NULL, 0, NULL, 0);
        if (filter_manifest_load(active_manifest_path, &active_manifest, true,
                    reason, sizeof(reason)) &&
                active_manifest.revision > current_revision)
            current_revision = active_manifest.revision;
        if (g_filter_update.manifest.revision <= current_revision) {
            app_log("GATE6_FILTER_UPDATE_CURRENT remote_revision=%llu current_revision=%llu",
                    g_filter_update.manifest.revision, current_revision);
            filter_update_remove_temporary_files();
            g_filter_update.active = false;
            filter_update_release_download(download);
            g_filter_update.stage = FILTER_DOWNLOAD_NONE;
            return;
        }
        unlink(FILTER_UPDATE_MANIFEST_TMP);
        filter_update_release_download(download);
        if (!filter_update_start_download(FILTER_DOWNLOAD_RULES,
                    g_filter_update.manifest.url))
            filter_update_fail("rules-download-start");
        return;
    }

    if (stat(FILTER_UPDATE_RULES_TMP, &st) != 0 || st.st_size < 1 ||
            (unsigned long long)st.st_size != g_filter_update.manifest.size) {
        filter_update_release_download(download);
        filter_update_fail("rules-size-mismatch");
        return;
    }
    {
        char actual_sha256[65];
        char update_directory[768];
        char candidate_path[768];

        if (!filter_sha256_file(FILTER_UPDATE_RULES_TMP, actual_sha256) ||
                strcasecmp(actual_sha256, g_filter_update.manifest.sha256) != 0) {
            filter_update_release_download(download);
            filter_update_fail("rules-sha256-mismatch");
            return;
        }
        filter_update_data_paths(update_directory, sizeof(update_directory),
                NULL, 0, NULL, 0, candidate_path, sizeof(candidate_path),
                NULL, 0);
        if (mkdir_if_needed(update_directory) != 0 ||
                copy_file_contents(FILTER_UPDATE_RULES_TMP, candidate_path) != 0) {
            filter_update_release_download(download);
            filter_update_fail("candidate-stage-write");
            return;
        }
        unlink(FILTER_UPDATE_RULES_TMP);
        snprintf(g_filter_update.candidate_path,
                sizeof(g_filter_update.candidate_path), "%s", candidate_path);
    }
    filter_update_release_download(download);
    if (!g_content_filter_manager || g_content_filter_installs[3].active) {
        filter_update_fail("compile-slot-unavailable");
        return;
    }
    browser_start_content_filter(g_content_filter_manager,
            &g_content_filter_installs[3], "general-update-candidate",
            g_filter_update.manifest.identifier, g_filter_update.candidate_path,
            CONTENT_FILTER_ROLE_UPDATE_COMPILE, false);
    app_log("GATE6_FILTER_UPDATE_VERIFIED revision=%llu version=%s bytes=%llu id=%s compile_only=1",
            g_filter_update.manifest.revision, g_filter_update.manifest.version,
            g_filter_update.manifest.size, g_filter_update.manifest.identifier);
}

static void filter_download_failed_cb(void *download, g_error_compat_t *error,
        void *user_data)
{
    (void)download;
    (void)user_data;
    g_filter_update.download_failed = true;
    snprintf(g_filter_update.download_error,
            sizeof(g_filter_update.download_error), "%s%s",
            g_filter_update.cancelling ? "cancelled:" : "download:",
            (error && error->message) ? error->message : "unknown");
    app_log("GATE6_FILTER_UPDATE_DOWNLOAD_FAILED stage=%d reason=%s cleanup=finished-signal",
            (int)g_filter_update.stage, g_filter_update.download_error);
}

static bool filter_update_start_download(filter_download_stage_t stage,
        const char *url)
{
    void *download;

    if (!g_webkit_view || !url || !g_webkit_web_view_download_uri_fn ||
            !g_signal_connect_data_fn)
        return false;
    if (stage == FILTER_DOWNLOAD_MANIFEST)
        unlink(FILTER_UPDATE_MANIFEST_TMP);
    else
        unlink(FILTER_UPDATE_RULES_TMP);
    g_filter_update.stage = stage;
    g_filter_update.cancelling = false;
    g_filter_update.download_failed = false;
    g_filter_update.download_error[0] = '\0';
    download = g_webkit_web_view_download_uri_fn(g_webkit_view, url);
    if (!download)
        return false;
    g_filter_update.download = download;
    g_signal_connect_data_fn(download, "decide-destination",
            (void *)filter_download_decide_destination_cb, NULL, NULL, 0);
    g_signal_connect_data_fn(download, "received-data",
            (void *)filter_download_received_data_cb, NULL, NULL, 0);
    g_signal_connect_data_fn(download, "finished",
            (void *)filter_download_finished_cb, NULL, NULL, 0);
    g_signal_connect_data_fn(download, "failed",
            (void *)filter_download_failed_cb, NULL, NULL, 0);
    app_log("GATE6_FILTER_UPDATE_START stage=%d url=%s", (int)stage, url);
    return true;
}

static void filter_update_compile_finished(bool success)
{
    char update_directory[768];
    char active_manifest_path[768];
    char active_rules_path[768];
    char active_rules_backup_path[832];
    char candidate_path[768];
    char manifest_text[2048];
    bool had_active_rules;

    filter_update_data_paths(update_directory, sizeof(update_directory),
            active_manifest_path, sizeof(active_manifest_path),
            active_rules_path, sizeof(active_rules_path),
            candidate_path, sizeof(candidate_path), NULL, 0);
    if (!success) {
        unlink(candidate_path);
        filter_update_fail("candidate-compile");
        return;
    }
    snprintf(active_rules_backup_path, sizeof(active_rules_backup_path),
            "%s.backup", active_rules_path);
    had_active_rules = access(active_rules_path, F_OK) == 0;
    if (had_active_rules &&
            rename(active_rules_path, active_rules_backup_path) != 0) {
        filter_update_fail("active-rules-backup");
        return;
    }
    if (rename(candidate_path, active_rules_path) != 0) {
        int promote_errno = errno;

        if (had_active_rules &&
                rename(active_rules_backup_path, active_rules_path) != 0) {
            app_log("GATE6_FILTER_UPDATE_RESTORE_FAIL reason=candidate-promote errno=%d backup=%s active=%s",
                    errno, active_rules_backup_path, active_rules_path);
        }
        errno = promote_errno;
        filter_update_fail("candidate-promote-rename");
        return;
    }
    snprintf(manifest_text, sizeof(manifest_text),
            "[filter]\n"
            "schema=1\n"
            "revision=%llu\n"
            "version=%s\n"
            "url=%s\n"
            "sha256=%s\n"
            "size=%llu\n"
            "identifier=%s\n",
            g_filter_update.manifest.revision,
            g_filter_update.manifest.version,
            g_filter_update.manifest.url,
            g_filter_update.manifest.sha256,
            g_filter_update.manifest.size,
            g_filter_update.manifest.identifier);
    if (!filter_update_write_text_atomic(active_manifest_path, manifest_text)) {
        int manifest_errno = errno;

        if (had_active_rules) {
            if (rename(active_rules_backup_path, active_rules_path) != 0) {
                app_log("GATE6_FILTER_UPDATE_RESTORE_FAIL reason=active-manifest-write errno=%d backup=%s active=%s",
                        errno, active_rules_backup_path, active_rules_path);
            }
        } else {
            unlink(active_rules_path);
        }
        errno = manifest_errno;
        filter_update_fail("active-manifest-write");
        return;
    }
    if (had_active_rules && unlink(active_rules_backup_path) != 0)
        app_log("GATE6_FILTER_UPDATE_BACKUP_CLEANUP_FAIL errno=%d path=%s",
                errno, active_rules_backup_path);
    app_log("GATE6_FILTER_UPDATE_READY revision=%llu version=%s id=%s activation=next-launch rollback=%s",
            g_filter_update.manifest.revision, g_filter_update.manifest.version,
            g_filter_update.manifest.identifier, FILTER_SOURCE_FILE);
    g_filter_update.active = false;
    g_filter_update.download = NULL;
    g_filter_update.stage = FILTER_DOWNLOAD_NONE;
}

static void browser_maybe_start_filter_update(void)
{
    char enabled[24];
    char manifest_url[1024];
    char last_check_path[768];
    char last_check_text[64];
    const char *enabled_source = NULL;
    const char *url_source = NULL;
    time_t now;
    unsigned long long last_check = 0;
    char host[256];
    char update_directory[768];
    char timestamp[64];

    if (g_filter_update.checked_this_session)
        return;
    g_filter_update.checked_this_session = true;
    if (!read_config_text(FILTER_UPDATE_FILE, "data/filter-update.txt",
                enabled, sizeof(enabled), &enabled_source) ||
            !browser_text_is_true(enabled)) {
        app_log("GATE6_FILTER_UPDATE enabled=0 source=%s network=0 writes=0",
                enabled_source ? enabled_source : "default-off");
        return;
    }
    if (!read_config_text(FILTER_UPDATE_URL_FILE, "data/filter-update-url.txt",
                manifest_url, sizeof(manifest_url), &url_source) ||
            !filter_https_host(manifest_url, host, sizeof(host))) {
        app_log("GATE6_FILTER_UPDATE enabled=0 reason=manifest-url-invalid source=%s",
                url_source ? url_source : "missing");
        return;
    }
    if (!g_webkit_web_view_download_uri_fn ||
            !g_webkit_download_set_destination_fn ||
            !g_webkit_download_set_allow_overwrite_fn ||
            !g_webkit_download_cancel_fn ||
            !g_webkit_download_get_response_fn ||
            !g_webkit_download_get_received_data_length_fn ||
            !g_webkit_uri_response_get_uri_fn ||
            !g_webkit_uri_response_get_content_length_fn ||
            !g_webkit_uri_response_get_status_code_fn ||
            !g_content_filter_manager ||
            !g_webkit_user_content_filter_store_new_fn ||
            !g_webkit_user_content_filter_store_load_fn ||
            !g_webkit_user_content_filter_store_load_finish_fn ||
            !g_webkit_user_content_filter_store_save_from_file_fn ||
            !g_webkit_user_content_filter_store_save_from_file_finish_fn) {
        app_log("GATE6_FILTER_UPDATE enabled=0 reason=api-unavailable");
        return;
    }
    filter_update_data_paths(update_directory, sizeof(update_directory),
            NULL, 0, NULL, 0, NULL, 0, last_check_path,
            sizeof(last_check_path));
    if (read_text_file_trimmed(last_check_path, last_check_text,
                sizeof(last_check_text)))
        last_check = strtoull(last_check_text, NULL, 10);
    now = time(NULL);
    if (last_check > 0 && now > 0 &&
            (unsigned long long)now < last_check + FILTER_UPDATE_INTERVAL_SECONDS) {
        app_log("GATE6_FILTER_UPDATE enabled=1 due=0 next_in_s=%llu",
                last_check + FILTER_UPDATE_INTERVAL_SECONDS -
                (unsigned long long)now);
        return;
    }
    if (mkdir_if_needed(update_directory) != 0) {
        app_log("GATE6_FILTER_UPDATE enabled=0 reason=data-dir errno=%d", errno);
        return;
    }
    snprintf(timestamp, sizeof(timestamp), "%llu\n", (unsigned long long)now);
    if (!filter_update_write_text_atomic(last_check_path, timestamp)) {
        app_log("GATE6_FILTER_UPDATE enabled=0 reason=last-check-write errno=%d", errno);
        return;
    }
    filter_update_remove_temporary_files();
    g_filter_update.active = true;
    snprintf(g_filter_update.manifest_url, sizeof(g_filter_update.manifest_url),
            "%s", manifest_url);
    snprintf(g_filter_update.manifest_host, sizeof(g_filter_update.manifest_host),
            "%s", host);
    app_log("GATE6_FILTER_UPDATE enabled=1 due=1 interval_s=%u source=%s host=%s",
            FILTER_UPDATE_INTERVAL_SECONDS,
            enabled_source ? enabled_source : "?", host);
    if (!filter_update_start_download(FILTER_DOWNLOAD_MANIFEST, manifest_url))
        filter_update_fail("manifest-download-start");
}

static void browser_install_document_start_policy(void)
{
    static const char *fast_style =
        "html,body,button,input,textarea,select,option{font-family:'Malgun Gothic',Arial,sans-serif!important;}"
        "*,*::before,*::after{animation-duration:.001s!important;animation-delay:0s!important;animation-iteration-count:1!important;transition-duration:0s!important;transition-delay:0s!important;}";
    static const char *font_preload_script =
        "(function(){'use strict';"
        "function isFontPreload(n){if(!n||String(n.tagName).toLowerCase()!=='link')return false;"
        "var r=String(n.rel||'').toLowerCase(),a=String(n.getAttribute('as')||'').toLowerCase(),h=String(n.href||'').toLowerCase();"
        "return r.indexOf('preload')>=0&&(a==='font'||/\\.(woff2?|ttf|otf)([?#]|$)/.test(h));}"
        "function drop(n){if(isFontPreload(n)&&n.parentNode)n.parentNode.removeChild(n);"
        "if(n&&n.querySelectorAll){var q=n.querySelectorAll(\"link[rel~='preload'][as='font'],link[rel~='preload'][href$='.woff'],link[rel~='preload'][href$='.woff2']\");"
        "for(var i=0;i<q.length;i++)if(q[i].parentNode)q[i].parentNode.removeChild(q[i]);}}"
        "drop(document);var o=new MutationObserver(function(ms){for(var i=0;i<ms.length;i++)for(var j=0;j<ms[i].addedNodes.length;j++)drop(ms[i].addedNodes[j]);});"
        "o.observe(document,{childList:true,subtree:true});function stop(){try{o.disconnect();}catch(e){}}"
        "if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',function(){setTimeout(stop,500);});setTimeout(stop,3000);})();";
    static const char *naver_preconnect_script =
        "(function(){'use strict';if(window.__bb10_preconnect)return;window.__bb10_preconnect=1;"
        "var hs=['https://ssl.pstatic.net','https://mm.pstatic.net'];"
        "function add(){var h=document.head||document.documentElement;if(!h)return false;"
        "for(var i=0;i<hs.length;i++){var l=document.createElement('link');l.rel='preconnect';l.href=hs[i];l.crossOrigin='anonymous';h.appendChild(l);}return true;}"
        "if(!add()){new MutationObserver(function(m,o){if(add())o.disconnect();}).observe(document,{childList:true,subtree:true});}})();";
    /* This is an event-loop delay probe, not a CPU profiler. Four timer
     * callbacks per second are aggregated in memory for 30 seconds; only the
     * load-finished and post-load summaries cross the process boundary. */
    static const char *performance_probe_script =
        "(function(){'use strict';if(window.top!==window||window.__bb10Perf)return;"
        "var interval=250,start=performance.now(),last=start,end=start+30000;"
        "var p={intervalMs:interval,startMs:start,lastMs:start,samples:0,delayed:0,delayMs:0,maxDelayMs:0,done:0};"
        "window.__bb10Perf=p;function tick(){var now=performance.now(),late=now-last-interval;"
        "p.samples++;p.lastMs=now;if(late>50){p.delayed++;p.delayMs+=late;if(late>p.maxDelayMs)p.maxDelayMs=late;}"
        "last=now;if(now<end)setTimeout(tick,interval);else p.done=1;}setTimeout(tick,interval);})();";
    static const char *touch_feedback_script =
        "(function(){'use strict';if(window.__bb10TouchFeedback)return;"
        "var active=null,timer=0,generation=0;"
        "function remove(){if(active){try{active.removeAttribute('data-bb10-touch-active');}catch(e){}active=null;}}"
        "function clear(delay){var token=++generation;if(timer){clearTimeout(timer);timer=0;}"
        "if(delay>0)timer=setTimeout(function(){if(token===generation)remove();},delay);else remove();}"
        "function actionable(n){var s='a,button,input,select,textarea,label,summary,[role=button],[onclick]';"
        "while(n&&n!==document&&n!==document.documentElement){var m=n.matches||n.webkitMatchesSelector;"
        "if(m&&m.call(n,s))return n;n=n.parentElement;}return null;}"
        "function area(r){return r&&r.width>0&&r.height>0?r.width*r.height:0;}"
        "function compact(raw,action){if(!raw||raw===action||!raw.getBoundingClientRect)return action;"
        "var ar=action.getBoundingClientRect(),aa=area(ar),n=raw,best=null,ba=0;"
        "while(n&&n!==action){if(n.getBoundingClientRect){var r=n.getBoundingClientRect(),a=area(r);"
        "if(r.width>=12&&r.height>=12&&a>ba&&a<aa*.75){best=n;ba=a;}}n=n.parentElement;}"
        "return best&&aa>4096&&aa>ba*3?best:action;}"
        "function show(raw){clear(0);var action=actionable(raw);if(!action)return false;"
        "var n=compact(raw,action);try{n.setAttribute('data-bb10-touch-active','1');active=n;return true;}catch(e){return false;}}"
        "function holdForPaint(){var token=++generation;function arm(){if(token!==generation)return;"
        "if(timer)clearTimeout(timer);timer=setTimeout(function(){if(token===generation)remove();},450);}"
        "if(window.requestAnimationFrame)requestAnimationFrame(function(){requestAnimationFrame(arm);});else setTimeout(arm,66);}"
        "window.__bb10TouchFeedback={clear:clear};"
        "function css(){if(document.getElementById('__bb10_touch_feedback'))return;"
        "var s=document.createElement('style');s.id='__bb10_touch_feedback';"
        "s.textContent=\"[data-bb10-touch-active='1']{outline:1px solid rgba(24,160,251,.95)!important;outline-offset:1px!important;box-shadow:none!important;background-color:rgba(24,160,251,.10)!important;}\";"
        "(document.head||document.documentElement).appendChild(s);}css();"
        "document.addEventListener('click',function(e){if(show(e.target))holdForPaint();},true);"
        "document.addEventListener('dragstart',function(){clear(0);},true);})();";
    static const char *logout_fallback_script =
        "(function(){'use strict';if(window.__bb10LogoutFallback)return;window.__bb10LogoutFallback=1;"
        "function action(n){while(n&&n!==document){var t=String(n.tagName||'').toLowerCase();"
        "if(t==='a'||t==='button'||t==='input'||t==='form'||n.getAttribute&&n.getAttribute('role')==='button')return n;n=n.parentNode;}return null;}"
        "function logoutLike(n){if(!n)return false;var h='',x='';try{h=String(n.href||n.action||n.getAttribute('data-href')||'');}catch(e){}"
        "try{x=String(n.innerText||n.value||n.getAttribute('aria-label')||'').replace(/\\s+/g,' ').toLowerCase();}catch(e){}"
        "return /(?:로그아웃|log\\s*out|sign\\s*out)/i.test(x)||/(?:logout|signout)/i.test(h);}"
        "function topGo(u){try{window.top.location.href=u;}catch(e){location.href=u;}}"
        "function naver(){return /(^|\\.)naver\\.com$/i.test(location.hostname);}"
        "document.addEventListener('click',function(e){var n=action(e.target);if(!logoutLike(n))return;"
        "if(naver()){e.preventDefault();e.stopImmediatePropagation();"
        "var u='https://nid.naver.com/nidlogin.logout?returl='+encodeURIComponent('https://m.naver.com/');"
        "console.info('BB10_LOGOUT_NAV target=naver');topGo(u);return;}"
        "var h='';try{h=String(n.href||n.action||n.getAttribute('data-href')||'');}catch(x){}"
        "if(/(?:logout|signout)/i.test(h)&&/^https?:\\/\\//i.test(h)){"
        "setTimeout(function(){if(document.documentElement.contains(n))topGo(h);},1500);}},true);})();";
    char language_script[2200];
    char policy_buf[24];
    char preconnect_buf[24];
    char hangul_buf[24];
    char touch_buf[24];
    char pinch_buf[24];
    char performance_buf[24];
    const char *policy_source = NULL;
    const char *preconnect_source = NULL;
    const char *hangul_source = NULL;
    const char *touch_source = NULL;
    const char *pinch_source = NULL;
    const char *performance_source = NULL;
    bool policy_enabled = true;
    bool preconnect_naver = false;
    bool performance_probe_enabled = true;
    char *input_bridge_script = NULL;
    size_t input_bridge_length = 0;
    char input_bridge_path[768];
    const char *input_bridge_path_used = INPUT_BRIDGE_SCRIPT_FILE;
    void *manager;
    void *content;

    if (read_config_text(LOG_DIR "/document-start-fast-policy.txt",
                "data/document-start-fast-policy.txt",
                policy_buf, sizeof(policy_buf), &policy_source)) {
        policy_enabled = strcasecmp(policy_buf, "off") != 0 && policy_buf[0] != '0';
    }
    if (read_config_text(LOG_DIR "/preconnect.txt", "data/preconnect.txt",
                preconnect_buf, sizeof(preconnect_buf), &preconnect_source)) {
        preconnect_naver = strcasecmp(preconnect_buf, "naver") == 0 ||
            browser_text_is_true(preconnect_buf);
    }
    if (read_config_text(LOG_DIR "/hangul-input.txt", "data/hangul-input.txt",
                hangul_buf, sizeof(hangul_buf), &hangul_source)) {
        g_hangul_input_feature_enabled = strcasecmp(hangul_buf, "off") != 0 &&
            hangul_buf[0] != '0';
    }
    if (read_config_text(LOG_DIR "/touch-highlight.txt", "data/touch-highlight.txt",
                touch_buf, sizeof(touch_buf), &touch_source)) {
        g_touch_highlight_enabled = strcasecmp(touch_buf, "off") != 0 &&
            touch_buf[0] != '0';
    }
    if (read_config_text(LOG_DIR "/pinch-zoom.txt", "data/pinch-zoom.txt",
                pinch_buf, sizeof(pinch_buf), &pinch_source)) {
        g_pinch_zoom_enabled = strcasecmp(pinch_buf, "off") != 0 &&
            pinch_buf[0] != '0';
    }
    if (read_config_text(LOG_DIR "/performance-probe.txt",
                "data/performance-probe.txt", performance_buf,
                sizeof(performance_buf), &performance_source)) {
        performance_probe_enabled = browser_text_is_true(performance_buf);
    }
    app_log("GATE9_HANGUL_INPUT enabled=%d mode=A toggle=Shift+Space source=%s",
            g_hangul_input_feature_enabled ? 1 : 0,
            hangul_source ? hangul_source : "default-on");

    if (!g_webkit_view || !g_webkit_web_view_get_user_content_manager_fn ||
            !g_webkit_user_content_manager_add_style_sheet_fn ||
            !g_webkit_user_content_manager_add_script_fn) {
        app_log("GATE6_DOCUMENT_START_POLICY unavailable view=%p manager_symbol=%p",
                g_webkit_view,
                (void *)g_webkit_web_view_get_user_content_manager_fn);
        return;
    }
    manager = g_webkit_web_view_get_user_content_manager_fn(g_webkit_view);
    if (!manager) {
        app_log("GATE6_DOCUMENT_START_POLICY unavailable manager=null");
        return;
    }

    browser_install_content_filters(manager);

    snprintf(language_script, sizeof(language_script),
            "(function(){'use strict';var l='%s',ls=[l,l.split('-')[0],'en-US','en'];"
            "function d(o,n,v){try{Object.defineProperty(o,n,{configurable:true,get:function(){return v;}});return true;}catch(e){return false;}}"
            "var p=window.Navigator&&Navigator.prototype;if(!p||!d(p,'language',l))d(navigator,'language',l);"
            "if(!p||!d(p,'languages',ls))d(navigator,'languages',ls);"
            "window.__bb10BrowserLanguage=l;"
            "if(/^ko(?:-|$)/i.test(l)&&location.hostname==='nid.naver.com'&&location.pathname==='/nidlogin.login'){"
            "try{var u=new URL(location.href),v=u.searchParams.get('locale')||'';"
            "if(!sessionStorage.getItem('__bb10NaverKo')&&(!v||/^en(?:[-_]?us)?$/i.test(v))){"
            "sessionStorage.setItem('__bb10NaverKo','1');u.searchParams.set('locale','ko_KR');location.replace(u.href);return;}}catch(e){}}"
            "})();", g_browser_language);
    if (g_webkit_user_script_new_fn && g_webkit_user_script_unref_fn) {
        content = g_webkit_user_script_new_fn(language_script, 1, 0, NULL, NULL);
        if (content) {
            g_webkit_user_content_manager_add_script_fn(manager, content);
            g_webkit_user_script_unref_fn(content);
        }
        app_log("GATE5_LANGUAGE_SCRIPT requested=%s installed=%d",
                g_browser_language, content ? 1 : 0);
    }

    if (performance_probe_enabled && g_webkit_user_script_new_fn &&
            g_webkit_user_script_unref_fn) {
        content = g_webkit_user_script_new_fn(performance_probe_script,
                1, 0, NULL, NULL);
        if (content) {
            g_webkit_user_content_manager_add_script_fn(manager, content);
            g_webkit_user_script_unref_fn(content);
        }
        app_log("GATE6_PERF_PROBE enabled=1 installed=%d interval_ms=250 window_ms=30000 source=%s kind=event-loop-delay-not-cpu",
                content ? 1 : 0,
                performance_source ? performance_source : "default-on");
    } else {
        app_log("GATE6_PERF_PROBE enabled=0 source=%s",
                performance_source ? performance_source : "safe-or-config");
    }

    input_bridge_script = read_text_file_allocated(INPUT_BRIDGE_SCRIPT_FILE,
            INPUT_BRIDGE_SCRIPT_MAX_BYTES, &input_bridge_length);
    if (!input_bridge_script) {
        const char *package_name = package_name_from_home(getenv("HOME"));
        if (package_name && package_name[0]) {
            snprintf(input_bridge_path, sizeof(input_bridge_path),
                    "/apps/%s/native/%s", package_name, INPUT_BRIDGE_SCRIPT_FILE);
            input_bridge_script = read_text_file_allocated(input_bridge_path,
                    INPUT_BRIDGE_SCRIPT_MAX_BYTES, &input_bridge_length);
            input_bridge_path_used = input_bridge_path;
        }
    }
    if (input_bridge_script && g_webkit_user_script_new_fn &&
            g_webkit_user_script_unref_fn) {
        /* ALL_FRAMES=0 is essential: WebKit performs the injection inside
         * every origin, so the bridge can reach cross-origin editor frames
         * without violating same-origin DOM access from the top document. */
        content = g_webkit_user_script_new_fn(input_bridge_script, 0, 0, NULL, NULL);
        if (content) {
            g_webkit_user_content_manager_add_script_fn(manager, content);
            g_webkit_user_script_unref_fn(content);
        }
        app_log("GATE9_INPUT_BRIDGE installed=%d frames=all bytes=%u path=%s",
                content ? 1 : 0, (unsigned int)input_bridge_length,
                input_bridge_path_used);
    } else {
        app_log("GATE9_INPUT_BRIDGE installed=0 errno=%d path=%s",
                errno, input_bridge_path_used);
    }
    free(input_bridge_script);

    if (g_webkit_user_script_new_fn && g_webkit_user_script_unref_fn) {
        content = NULL;
        content = g_webkit_user_script_new_fn(logout_fallback_script, 0, 0, NULL, NULL);
        if (content) {
            g_webkit_user_content_manager_add_script_fn(manager, content);
            g_webkit_user_script_unref_fn(content);
        }
        app_log("GATE9_LOGOUT_FALLBACK installed=%d frames=all", content ? 1 : 0);
    }

    if (policy_enabled && g_webkit_user_style_sheet_new_fn &&
            g_webkit_user_style_sheet_unref_fn && g_webkit_user_script_new_fn &&
            g_webkit_user_script_unref_fn) {
        /* enum values in WPE 2.40.5: ALL_FRAMES=0, TOP_FRAME=1;
         * USER_STYLE_LEVEL=0; DOCUMENT_START=0. */
        content = g_webkit_user_style_sheet_new_fn(fast_style, 1, 0, NULL, NULL);
        if (content) {
            g_webkit_user_content_manager_add_style_sheet_fn(manager, content);
            g_webkit_user_style_sheet_unref_fn(content);
        }
        content = g_webkit_user_script_new_fn(font_preload_script, 1, 0, NULL, NULL);
        if (content) {
            g_webkit_user_content_manager_add_script_fn(manager, content);
            g_webkit_user_script_unref_fn(content);
        }
        app_log("GATE6_DOCUMENT_START_POLICY enabled=1 font=MalgunGothic animation=snap font_preload=remove source=%s",
                policy_source ? policy_source : "default-on");
    } else {
        app_log("GATE6_DOCUMENT_START_POLICY enabled=0 source=%s",
                policy_source ? policy_source : "config-off");
    }

    if (preconnect_naver && g_webkit_user_script_new_fn &&
            g_webkit_user_script_unref_fn) {
        content = g_webkit_user_script_new_fn(naver_preconnect_script, 1, 0, NULL, NULL);
        if (content) {
            g_webkit_user_content_manager_add_script_fn(manager, content);
            g_webkit_user_script_unref_fn(content);
        }
        app_log("GATE5_PRECONNECT profile=naver hosts=2 installed=%d source=%s",
                content ? 1 : 0,
                preconnect_source ? preconnect_source : "default");
    } else {
        app_log("GATE5_PRECONNECT profile=off hosts=0 source=%s",
                preconnect_source ? preconnect_source : "default-off");
    }

    if (g_touch_highlight_enabled && g_webkit_user_script_new_fn &&
            g_webkit_user_script_unref_fn) {
        /* ALL_FRAMES=0: iframe-hosted login/editor controls need the same
         * visual click feedback as the top document. */
        content = g_webkit_user_script_new_fn(touch_feedback_script, 0, 0, NULL, NULL);
        if (content) {
            g_webkit_user_content_manager_add_script_fn(manager, content);
            g_webkit_user_script_unref_fn(content);
        }
        app_log("GATE9_TOUCH_HIGHLIGHT enabled=1 installed=%d source=%s",
                content ? 1 : 0, touch_source ? touch_source : "default-on");
    } else {
        app_log("GATE9_TOUCH_HIGHLIGHT enabled=0 source=%s",
                touch_source ? touch_source : "config-off");
    }
    app_log("GATE9_PINCH_ZOOM enabled=%d mode=screen-compositor min_pct=100 max_pct=300 source=%s",
            g_pinch_zoom_enabled ? 1 : 0,
            pinch_source ? pinch_source : "default-on");
}

/* b85/b100: product-page lightening fallback. Network ad/tracker blocking is
 * now handled before dispatch by WebKit's compiled content filter. This small
 * script keeps media quiescent and single-tab navigation intact without a
 * permanent whole-DOM observer or site-specific selectors. */
static void browser_apply_fast_page_policy(const char *reason)
{
    static const char *script =
        "(function(){try{"
        "var d=document,h=d.head||d.documentElement,s=d.getElementById('__bb10_fast_policy');"
        "if(!s&&h){s=d.createElement('style');s.id='__bb10_fast_policy';"
        "s.textContent=\"html,body,button,input,textarea,select{font-family:'Malgun Gothic',Arial,sans-serif!important;}"
        "*:not([class*='icon']):not([class*='ico']):not([class*='symbol']){animation-duration:.001s!important;animation-iteration-count:1!important;transition-duration:0s!important;}"
        "video:not([controls]),audio:not([controls]){display:none!important;}\";h.appendChild(s);}"
        "var q=d.querySelectorAll(\"link[rel='preload'][as='font']\");"
        "for(var i=0;i<q.length;i++){if(q[i].parentNode)q[i].parentNode.removeChild(q[i]);}"
        "q=d.querySelectorAll('video,audio');"
        "for(i=0;i<q.length;i++){try{q[i].autoplay=false;q[i].preload='none';q[i].pause();}catch(x){}}"
        "if(!window.__bb10_single_tab_nav){window.__bb10_single_tab_nav=1;"
        "d.addEventListener('click',function(ev){var n=ev.target;"
        "while(n&&n!==d&&String(n.tagName).toLowerCase()!=='a')n=n.parentNode;"
        "if(n&&String(n.target).toLowerCase()==='_blank')n.target='_self';},true);}"
        "window.open=function(u){if(u){window.location.assign(String(u));return window;}return null;};"
        "}catch(e){}})();";

    if (!g_webkit_view || !g_webkit_web_view_run_javascript_fn) {
        app_log("GATE6_FAST_PAGE_POLICY unavailable reason=%s view=%p run_js=%p",
                reason ? reason : "unknown", g_webkit_view,
                (void *)g_webkit_web_view_run_javascript_fn);
        return;
    }

    g_webkit_web_view_run_javascript_fn(g_webkit_view, script, NULL, NULL, NULL);
    app_log("GATE6_FAST_PAGE_POLICY applied reason=%s font=MalgunGothic webfont_preload=remove media=defer ads=network-filter single_tab=1",
            reason ? reason : "unknown");
}

static void webkit_load_changed_cb(void *web_view, int load_event, void *user_data)
{
    (void)user_data;
    app_log("webkit load-changed view=%p event=%d", web_view, load_event);

    if (g_state.browser_ready && web_view == g_webkit_view) {
        browser_refresh_uri(&g_state, web_view);
        browser_refresh_title(&g_state);
        if (load_event == 0) {
            g_state.browser_engine_parked = false;
            g_loading_cover_visible = !g_loading_cover_retired;
            g_loading_paint_probe_pending = false;
            g_loading_paint_last_probe_ms = 0;
            g_loading_cover_started_ms = now_ms();
            g_loading_cover_generation++;
            g_native_overlay_dirty = true;
            app_log("GATE0_LOADING_COVER_%s reason=load-start mode=%s",
                    g_loading_cover_visible ? "SHOW" : "SKIP",
                    g_loading_cover_retired ? "persistent-toolbar" : "initial-cover");
            g_state.browser_load_in_progress = true;
            g_state.browser_load_progress_pct = 5;
            g_state.browser_last_progress_refresh_ms = 0;
            g_state.browser_load_timed_out = false;
            g_state.browser_load_committed = false;
            g_state.browser_perf_followup_due_ms = 0;
            g_state.browser_dom_probes = 0;
            g_state.browser_last_dom_probe_ms = 0;
            g_state.browser_last_heartbeat_ms = 0;
            g_state.browser_editor_active = false;
            g_state.browser_editor_rich = false;
            /* Every navigation owns a fresh timeout/progress clock. b93 kept
             * the first navigation timestamp and reported immediate 120s
             * timeouts on later clicks. */
            g_state.browser_load_started_ms = now_ms();
            set_browser_status(&g_state, "Started %s",
                    g_state.browser_committed_url[0] ? g_state.browser_committed_url : "(unknown)");
        } else if (load_event == 2) {
            g_state.browser_load_committed = true;
            if (g_state.browser_load_progress_pct < 50) {
                g_state.browser_load_progress_pct = 50;
                g_native_overlay_dirty = true;
            }
            set_browser_status(&g_state, "Committed");
            app_log("GATE8_COMMIT_BEGIN url=%s title=%s freemem_mb=%lld mode=%s",
                    g_state.browser_committed_url[0] ? g_state.browser_committed_url : "(unknown)",
                    g_state.browser_title[0] ? g_state.browser_title : "(null)",
                    device_free_memory_mb(),
                    browser_mode_name(g_state.browser_mode));
            browser_apply_fast_page_policy("committed");
            browser_probe_dom("committed");
            app_log("GATE8_COMMIT_AFTER_PROBE url=%s title=%s freemem_mb=%lld",
                    g_state.browser_committed_url[0] ? g_state.browser_committed_url : "(unknown)",
                    g_state.browser_title[0] ? g_state.browser_title : "(null)",
                    device_free_memory_mb());
        } else if (load_event == 3) {
            g_state.browser_load_in_progress = false;
            g_state.browser_load_progress_pct = 100;
            g_state.browser_last_load_finish_ms = now_ms();
            g_state.browser_perf_followup_due_ms =
                g_state.browser_last_load_finish_ms + 10000;
            if (g_state.browser_governor_interaction_grace_until_ms <
                    g_state.browser_last_load_finish_ms + BROWSER_GOV_POST_LOAD_GRACE_MS) {
                g_state.browser_governor_interaction_grace_until_ms =
                    g_state.browser_last_load_finish_ms + BROWSER_GOV_POST_LOAD_GRACE_MS;
            }
            g_state.browser_repaint_nudge_pending = true;
            g_state.browser_post_load_probes = 0;
            g_state.browser_load_timed_out = false;
            g_state.browser_load_committed = true;
            set_browser_status(&g_state, "Loaded %s",
                    g_state.browser_title[0] ? g_state.browser_title : "(untitled)");
            app_log("GATE5_LOAD_FINISHED title=%s url=%s",
                    g_state.browser_title[0] ? g_state.browser_title : "(untitled)",
                    g_state.browser_committed_url[0] ? g_state.browser_committed_url : "(unknown)");
            app_log("GATE9_POST_LOAD_GRACE ms=%d soft_suspend_mb=%d hard_guard_mb=%d",
                    BROWSER_GOV_POST_LOAD_GRACE_MS, BROWSER_GOV_SUSPEND_MB,
                    g_state.browser_mem_guard_mb);
            browser_apply_fast_page_policy("load-finished");
            browser_probe_language();
            browser_probe_login_state();
            browser_probe_waterfall("load-finished");
            browser_probe_dom("load-finished");
            /* Update checks are intentionally post-load so they never compete
             * with the first page. The default-off path performs no network
             * request and no updater-owned write. */
            browser_maybe_start_filter_update();
            if (g_loading_cover_visible) {
                g_loading_cover_visible = false;
                g_loading_cover_retired = true;
                g_native_overlay_dirty = true;
                app_log("GATE0_LOADING_COVER_HIDE reason=load-finished cover_ms=%lld",
                        g_loading_cover_started_ms > 0 ?
                        now_ms() - g_loading_cover_started_ms : -1);
            }
        }
    }
}

static int webkit_load_failed_cb(void *web_view,
        int load_event,
        const char *failing_uri,
        g_error_compat_t *error,
        void *user_data)
{
    (void)user_data;
    app_log("webkit load-failed view=%p event=%d uri=%s error_domain=%u error_code=%d message=%s",
            web_view,
            load_event,
            failing_uri ? failing_uri : "(null)",
            error ? error->domain : 0,
            error ? error->code : 0,
            (error && error->message) ? error->message : "(null)");
    if (g_state.browser_ready && web_view == g_webkit_view) {
        g_state.browser_load_in_progress = false;
        g_state.browser_load_progress_pct = 0;
        g_loading_cover_visible = false;
        g_loading_paint_probe_pending = false;
        g_native_overlay_dirty = true;
        set_browser_status(&g_state, "Load failed: %s",
                (error && error->message) ? error->message : "unknown");
        app_log("GATE5_LOAD_FAILED uri=%s message=%s",
                failing_uri ? failing_uri : "(null)",
                (error && error->message) ? error->message : "(null)");
    }
    return 0;
}

static int webkit_load_failed_with_tls_errors_cb(void *web_view,
        const char *failing_uri,
        void *certificate,
        unsigned int tls_errors,
        void *user_data)
{
    (void)user_data;
    app_log("webkit load-failed-with-tls-errors view=%p uri=%s certificate=%p tls_errors=0x%x returning_ignore=1",
            web_view,
            failing_uri ? failing_uri : "(null)",
            certificate,
            tls_errors);
    if (g_state.browser_ready && web_view == g_webkit_view) {
        set_browser_status(&g_state, "TLS warning ignored: 0x%x", tls_errors);
        app_log("GATE5_TLS_WARNING uri=%s tls_errors=0x%x",
                failing_uri ? failing_uri : "(null)", tls_errors);
    }
    return 1;
}

static void browser_show_timeout_page(app_state_t *state)
{
    static const char *html =
        "<!doctype html>"
        "<meta charset='utf-8'>"
        "<title>BB10Browser Load Timeout</title>"
        "<style>"
        "html,body{margin:0;background:white;color:#111;font:26px sans-serif;}"
        "main{padding:32px;}"
        "h1{font-size:36px;margin:0 0 18px;color:#b00020;}"
        "p{margin:12px 0;line-height:1.35;}"
        "</style>"
        "<main>"
        "<h1>Page load timed out</h1>"
        "<p>The WebKit view is visible, but the remote page did not finish loading.</p>"
        "<p>Press R to retry, or edit the URL from the toolbar.</p>"
        "</main>";

    if (!g_webkit_view || !g_webkit_web_view_load_html_fn) {
        return;
    }

    g_webkit_web_view_load_html_fn(g_webkit_view, html, "about:blank");
    snprintf(state->browser_title, sizeof(state->browser_title), "BB10Browser Load Timeout");
    app_log("GATE5_TIMEOUT_PAGE_SHOWN");
}

static void browser_check_load_timeout(app_state_t *state)
{
    long long elapsed;

    if (!state->browser_ready || !state->browser_load_in_progress ||
            state->browser_load_timed_out || state->browser_load_started_ms <= 0) {
        return;
    }

    elapsed = now_ms() - state->browser_load_started_ms;
    if (elapsed < BROWSER_LOAD_TIMEOUT_MS) {
        return;
    }

    state->browser_load_timed_out = true;
    set_browser_status(state, "Still loading after %ds: %s",
            BROWSER_LOAD_TIMEOUT_MS / 1000,
            state->browser_committed_url[0] ? state->browser_committed_url : "(unknown)");
    app_log("GATE6_LOAD_TIMEOUT_NONDESTRUCTIVE elapsed_ms=%lld url=%s title=%s committed=%d mode=%s",
            elapsed,
            state->browser_committed_url[0] ? state->browser_committed_url : "(unknown)",
            state->browser_title[0] ? state->browser_title : "(null)",
            state->browser_load_committed ? 1 : 0,
            browser_mode_name(state->browser_mode));
    browser_probe_dom("timeout-nondestructive");
}

static void browser_recover_after_web_process_death(const char *cause)
{
    app_state_t *state = &g_state;
    const char *url = state->browser_committed_url[0] ?
        state->browser_committed_url : BROWSER_DEFAULT_URL;
    long long now = now_ms();

    state->browser_load_in_progress = false;
    state->browser_load_committed = false;
    state->browser_page_suspended = false;
    state->browser_engine_parked = true;
    g_loading_cover_visible = true;
    g_loading_cover_retired = false;
    g_loading_cover_started_ms = 0;
    g_loading_paint_probe_pending = false;
    g_native_overlay_dirty = true;

    /* Loading the crash page relaunches the WebProcess; if that relaunch also
     * dies, an unbounded loop respawns the process several times a second.
     * Allow only a couple of automatic recoveries per minute, then stop and
     * leave recovery to an explicit user action (R key). */
    if (state->browser_recover_window_start_ms <= 0 ||
            now - state->browser_recover_window_start_ms >= BROWSER_RECOVER_WINDOW_MS) {
        state->browser_recover_window_start_ms = now;
        state->browser_recover_count = 0;
    }
    state->browser_recover_count++;

    set_browser_status(state, "WebProcess died (%s)", cause);
    app_log("WEB_PROCESS_DEAD_FINAL cause=%s url=%s mode=%s freemem_mb=%lld recover_count=%d",
            cause, url, browser_mode_name(state->browser_mode),
            device_free_memory_mb(), state->browser_recover_count);

    if (state->browser_recover_count > BROWSER_RECOVER_MAX_PER_WINDOW) {
        set_browser_status(state, "WebProcess crash loop: press R to retry");
        app_log("GATE9_RECOVER_BACKOFF count=%d window_ms=%d",
                state->browser_recover_count, BROWSER_RECOVER_WINDOW_MS);
        return;
    }

    /* b47: the overnight logs show the phone kernel-resets at the moment a
     * REPLACEMENT WebProcess brings up its GL context against the driver the
     * previous process just poisoned (the 02:07 run died mid
     * ProcessLauncher::create). Never respawn automatically after a crash:
     * park with a status line and let the user decide (R). auto-recover.txt
     * = on restores the old behavior. */
    if (!state->browser_auto_recover) {
        set_browser_status(state, "Web engine stopped (%s) - press R to reload", cause);
        app_log("GATE9_RECOVER_PARKED cause=%s (auto-recover off; press R)", cause);
        return;
    }

    if (g_webkit_view && g_webkit_web_view_load_html_fn) {
        g_webkit_web_view_load_html_fn(g_webkit_view,
                "<!doctype html><meta charset='utf-8'>"
                "<title>BB10Browser WebProcess Crash</title>"
                "<body style='font:26px sans-serif;padding:32px;'>"
                "<h1 style='color:#b00020;'>Web process crashed</h1>"
                "<p>JavaScript stayed enabled. "
                "Press R to retry, or J to change the JavaScript mode manually.</p>",
                "about:blank");
    }
}

static void webkit_web_process_terminated_cb(void *web_view, int reason, void *user_data)
{
    const char *reason_name = reason == 0 ? "crashed" :
        reason == 1 ? "exceeded-memory-limit" :
        reason == 2 ? "terminated-by-api" : "unknown";

    (void)user_data;
    app_log("GATE7_WEB_PROCESS_TERMINATED view=%p reason=%d name=%s freemem_mb=%lld",
            web_view, reason, reason_name, device_free_memory_mb());

    if (g_state.browser_ready && web_view == g_webkit_view) {
        browser_recover_after_web_process_death(reason_name);
    }
}

static void browser_governor_suspend_page(app_state_t *state, long long free_mb)
{
    if (state->browser_engine_parked || state->browser_page_suspended ||
            !g_wpe_view_backend ||
            !g_wpe_view_backend_remove_activity_state_fn) {
        return;
    }

    g_wpe_view_backend_remove_activity_state_fn(g_wpe_view_backend,
            WPE_VIEW_ACTIVITY_STATE_VISIBLE);
    state->browser_page_suspended = true;
    set_browser_status(state, "Memory saver: paused (touch to resume)");
    app_log("GATE9_GOVERNOR_SUSPEND freemem_mb=%lld", free_mb);
}

static void browser_governor_resume_page(app_state_t *state, const char *reason)
{
    if (state->browser_engine_parked || !state->browser_page_suspended ||
            !g_wpe_view_backend ||
            !g_wpe_view_backend_add_activity_state_fn) {
        return;
    }

    /* b41: while the drain watchdog holds the page down, neither the memory
     * governor's hysteresis nor a touch may resume it — the resets strike at
     * 800-900MB free, far above the governor's resume threshold. */
    if (state->browser_drain_hold_until_ms > 0 &&
            now_ms() < state->browser_drain_hold_until_ms &&
            strcmp(reason, "drain-stopped") != 0) {
        /* b43: this fires on every loop pass while held — log at most 1/5s. */
        static long long last_held_log_ms;
        if (now_ms() - last_held_log_ms >= 5000) {
            last_held_log_ms = now_ms();
            app_log("GATE9_GOVERNOR_RESUME_HELD reason=%s hold_ms_left=%lld",
                    reason, state->browser_drain_hold_until_ms - now_ms());
        }
        return;
    }

    g_wpe_view_backend_add_activity_state_fn(g_wpe_view_backend,
            WPE_VIEW_ACTIVITY_STATE_VISIBLE);
    state->browser_page_suspended = false;
    browser_force_repaint("governor-resume");
    set_browser_status(state, "Resumed");
    app_log("GATE9_GOVERNOR_RESUME reason=%s freemem_mb=%lld",
            reason, device_free_memory_mb());
}

/* Keep memory usage inside a healthy band instead of running into hard caps:
 * clear WebKit caches when free RAM narrows, pause page activity (timers,
 * animations, rendering) when it narrows further, resume with hysteresis. */
static void browser_run_memory_governor(app_state_t *state, long long free_mb, long long now)
{
    bool post_load_grace;
    bool editor_grace;

    if (state->browser_engine_parked) {
        return;
    }
    post_load_grace = state->browser_last_load_finish_ms > 0 &&
        now - state->browser_last_load_finish_ms < BROWSER_GOV_POST_LOAD_GRACE_MS;
    editor_grace = state->browser_editor_active ||
        (state->browser_editor_last_activity_ms > 0 &&
         now - state->browser_editor_last_activity_ms < BROWSER_GOV_EDITOR_IDLE_GRACE_MS);
    if (free_mb < BROWSER_GOV_CACHE_CLEAR_MB &&
            g_webkit_web_context_clear_cache_fn && g_webkit_context &&
            (state->browser_last_cache_clear_ms <= 0 ||
             now - state->browser_last_cache_clear_ms >= BROWSER_GOV_CACHE_CLEAR_INTERVAL_MS)) {
        state->browser_last_cache_clear_ms = now;
        g_webkit_web_context_clear_cache_fn(g_webkit_context);
        app_log("GATE9_GOVERNOR_CLEAR_CACHE freemem_mb=%lld", free_mb);
    }

    /* b96: the normal Q20 working set sits around 700-740MB free. Suspending
     * at 720MB therefore turned the governor into a one-way black-screen
     * latch: a touch resumed the page briefly, then the same interaction
     * pushed free RAM below 720MB and hid it again. Keep a loading or recently
     * used page visible; the independent memory guard still terminates a
     * sustained runaway or an emergency below 500MB. */
    if (!state->browser_page_suspended &&
            !state->browser_load_in_progress &&
            !post_load_grace &&
            !editor_grace &&
            free_mb < BROWSER_GOV_SUSPEND_MB &&
            now >= state->browser_governor_interaction_grace_until_ms) {
        browser_governor_suspend_page(state, free_mb);
    } else if (state->browser_page_suspended && free_mb > BROWSER_GOV_RESUME_MB) {
        browser_governor_resume_page(state, "memory-recovered");
    }
}

/* b41 drain watchdog. Both kernel resets struck while system-wide free RAM
 * drained at 1.5-2.5MB/s with every browser process small (71MB) and free
 * memory still at 799-865MB — the phone dies long before any absolute
 * threshold. Protect the PHONE first: on a sustained drain stop page
 * activity; if RAM keeps draining anyway, drop the WebProcess. The page may
 * degrade; the phone must survive. The suspend doubles as the discriminating
 * experiment: drain stops => the eater is driven by our rendering path;
 * drain continues => it lives outside the page's control. */
static void browser_run_drain_watchdog(app_state_t *state, long long free_mb, long long now)
{
    long long window_ms;
    long long drop_mb;
    long long threshold_mb = 50;
    long long rate_drop_mb = 0;
    bool rate_trip = false;
    int i;

    if (!state->browser_ready || state->browser_engine_parked) {
        return;
    }

    /* b45: a legit naver load bursts 90MB/23s (3.9MB/s) — the same signature
     * as the historical "fatal drains", so rate detection during the load
     * phase only kills healthy loads (b44 crash loop). While loading (and a
     * settle window after), stand down entirely; the governor's absolute
     * floors (<800 cache clear, <720 suspend, <400 hard guard) still
     * protect the phone from a load that truly runs away. Idle drains stay
     * covered. */
    if (state->browser_load_in_progress ||
            (state->browser_last_load_finish_ms > 0 &&
             now - state->browser_last_load_finish_ms < 45000)) {
        state->browser_drain_anchor_free_mb = free_mb;
        state->browser_drain_anchor_ms = now;
        for (i = 0; i < 8; i++) {
            state->browser_drain_ring_ms[i] = 0;
        }
        if (state->browser_drain_stage == 1) {
            app_log("GATE9_DRAIN_WATCHDOG stage=0 action=release-for-load freemem_mb=%lld", free_mb);
            state->browser_drain_stage = 0;
            state->browser_drain_hold_until_ms = 0;
            browser_governor_resume_page(state, "drain-stopped");
        }
        return;
    }

    /* Rate detector: healthy naver loads drain <1MB/s sustained, the fatal
     * drains run 2.5-3.1MB/s. A >=20MB fall inside 12s (~1.7MB/s) separates
     * them cleanly and trips ~14s into a runaway instead of ~29s. */
    {
        int ring = state->browser_drain_ring_idx % 8;
        state->browser_drain_ring_ms[ring] = now;
        state->browser_drain_ring_free[ring] = free_mb;
        state->browser_drain_ring_idx++;
        for (i = 0; i < 8; i++) {
            if (state->browser_drain_ring_ms[i] <= 0 ||
                    now - state->browser_drain_ring_ms[i] > 12000) {
                continue;
            }
            if (state->browser_drain_ring_free[i] - free_mb > rate_drop_mb) {
                rate_drop_mb = state->browser_drain_ring_free[i] - free_mb;
            }
        }
        rate_trip = rate_drop_mb >= 20;
    }

    if (state->browser_drain_anchor_free_mb <= 0 ||
            free_mb > state->browser_drain_anchor_free_mb) {
        state->browser_drain_anchor_free_mb = free_mb;
        state->browser_drain_anchor_ms = now;
    }
    window_ms = now - state->browser_drain_anchor_ms;
    if (window_ms > 180000) {
        /* Re-anchor so ordinary slow growth never accumulates into a trip. */
        state->browser_drain_anchor_free_mb = free_mb;
        state->browser_drain_anchor_ms = now;
        window_ms = 0;
    }
    drop_mb = state->browser_drain_anchor_free_mb - free_mb;
    if (rate_trip && drop_mb < threshold_mb) {
        drop_mb = threshold_mb; /* rate detector overrides the slow path */
        app_log("GATE9_DRAIN_RATE_TRIP drop12s_mb=%lld freemem_mb=%lld idle=1",
                rate_drop_mb, free_mb);
    }

    if (state->browser_drain_stage == 0) {
        if (drop_mb >= threshold_mb && window_ms <= 150000) {
            state->browser_drain_stage = 1;
            state->browser_drain_stage1_ms = now;
            state->browser_drain_stage1_free_mb = free_mb;
            state->browser_last_memdump_ms = 0; /* allow next pressure-triggered dump */
            app_log("GATE9_DRAIN_WATCHDOG stage=1 action=%s drop_mb=%lld window_ms=%lld freemem_mb=%lld loading=%d",
                    state->browser_drain_policy_terminate ? "terminate" :
                    (state->browser_drain_policy_suspend ? "suspend" : "observe"),
                    drop_mb, window_ms, free_mb,
                    state->browser_load_in_progress ? 1 : 0);
            if (state->browser_drain_policy_terminate) {
                /* drain-policy.txt=terminate: shed the WebProcess the moment
                 * a runaway drain is seen. */
                state->browser_drain_stage = 0;
                state->browser_drain_anchor_free_mb = 0;
                state->browser_drain_hold_until_ms = now + 120000;
                if (g_webkit_view && g_webkit_web_view_terminate_web_process_fn) {
                    g_webkit_web_view_terminate_web_process_fn(g_webkit_view);
                }
            } else if (state->browser_drain_policy_suspend) {
                state->browser_drain_hold_until_ms = now + 90000;
                browser_governor_suspend_page(state, free_mb);
            }
            /* default: observe-only — telemetry logged, page untouched. */
        }
        return;
    }

    if (state->browser_drain_stage == 1) {
        long long since_stage1 = now - state->browser_drain_stage1_ms;

        if (free_mb >= state->browser_drain_stage1_free_mb + 20 ||
                (since_stage1 >= 20000 &&
                 free_mb >= state->browser_drain_stage1_free_mb - 10)) {
            /* Drain stopped after the suspend: rendering-driven consumer. */
            app_log("GATE9_DRAIN_WATCHDOG stage=0 action=recovered freemem_mb=%lld stage1_mb=%lld since_ms=%lld",
                    free_mb, state->browser_drain_stage1_free_mb, since_stage1);
            state->browser_drain_stage = 0;
            state->browser_drain_hold_until_ms = 0;
            state->browser_drain_anchor_free_mb = free_mb;
            state->browser_drain_anchor_ms = now;
            browser_governor_resume_page(state, "drain-stopped");
        } else if (since_stage1 >= 15000 &&
                free_mb < state->browser_drain_stage1_free_mb - 20) {
            state->browser_last_memdump_ms = 0; /* allow next pressure-triggered dump */
            app_log("GATE9_DRAIN_WATCHDOG stage=2 action=%s freemem_mb=%lld stage1_mb=%lld",
                    state->browser_drain_policy_suspend ? "terminate-webprocess" : "observe",
                    free_mb, state->browser_drain_stage1_free_mb);
            state->browser_drain_stage = 0;
            state->browser_drain_anchor_free_mb = 0;
            /* b52: escalate to termination only when the operator opted into
             * active policies; observe-only never touches a healthy session.
             * The 400MB hard guard still covers real OOM. */
            if (state->browser_drain_policy_suspend || state->browser_drain_policy_terminate) {
                state->browser_drain_hold_until_ms = now + 120000;
                if (g_webkit_view && g_webkit_web_view_terminate_web_process_fn) {
                    g_webkit_web_view_terminate_web_process_fn(g_webkit_view);
                }
            }
        }
    }
}

/* b59: a session inheriting a wedged driver fails even 1x1 texture
 * allocations from birth; continuing to submit GL escalates to a watchdog
 * phone reset. Detect the poisoned signature early (0x505 in the child log
 * within 25s of browser start) and stand the renderer down instead. */
static void browser_check_poisoned_session(app_state_t *state)
{
    long long now;
    FILE *child_log;
    static char poison_buf[16384];
    size_t got;
    int fail_count = 0;
    const char *cursor;

    if (!state || !state->browser_ready || state->browser_engine_parked ||
            state->browser_poison_declared ||
            state->browser_load_started_ms <= 0) {
        return;
    }

    now = now_ms();
    if (now - state->browser_load_started_ms > 25000) {
        return; /* window passed - transient fails later self-heal instead */
    }
    if (state->browser_poison_last_check_ms > 0 &&
            now - state->browser_poison_last_check_ms < 3000) {
        return;
    }
    state->browser_poison_last_check_ms = now;

    {
        char child_log_path[256];
        snprintf(child_log_path, sizeof(child_log_path),
                "%s/wpe-child-0-9.stderr.log", g_child_log_dir);
        child_log = fopen(child_log_path, "r");
    }
    if (!child_log) {
        return;
    }
    got = fread(poison_buf, 1, sizeof(poison_buf) - 1, child_log);
    fclose(child_log);
    poison_buf[got] = 0;

    cursor = poison_buf;
    while ((cursor = strstr(cursor, "err=0x505")) != NULL) {
        fail_count++;
        cursor += 9;
    }

    if (fail_count >= 3) {
        state->browser_poison_declared = true;
        state->browser_drain_hold_until_ms = now + 600000;
        browser_governor_suspend_page(state, device_free_memory_mb());
        set_browser_status(state, "GPU driver poisoned - REBOOT PHONE to fix");
        app_log("GATE9_POISONED_SESSION fails=%d - renderer stood down; phone reboot required",
                fail_count);
    }
}

/* b63/b80: three-band adaptive pacing, now carried through a per-session
 * /dev/shmem file that the backend re-reads. The nondeterministic 'dies during first paint'
 * death is a GPU flood: naver's initial tile storm sometimes overruns the
 * driver before load-finished. Throttle the LOAD phase hard (5fps, 200ms/
 * frame) so the first-paint tiles are spread out and can never flood, then
 * 30fps active, 10fps idle. Crispness (1.5x zoom) is untouched — this only
 * paces WHEN tiles go to the GPU, not how many pixels. */
/* b74: force a full relayout+repaint. Pages coming back from the hidden
 * activity state (deep idle, memory governor) show a stale frozen frame:
 * WebKit dropped their tiles while hidden and repaints only on damage -
 * the b58 lesson. A hair's-width zoom toggle damages everything. */
/* b74/b93: touch/scroll-active interval. b93 moves this band to 16ms (~60fps)
 * while keeping load and idle at their established stability values. */
static int browser_active_frame_ms(void)
{
    static int cached = 16;
    static long long last_read_ms;

    if (now_ms() - last_read_ms >= 5000) {
        char buf[16];
        const char *src = NULL;
        last_read_ms = now_ms();
        if (read_config_text(LOG_DIR "/active-frame-ms.txt",
                    "data/active-frame-ms.txt", buf, sizeof(buf), &src)) {
            char *end = NULL;
            long parsed = strtol(buf, &end, 10);
            if (end != buf && parsed >= 16 && parsed <= 100)
                cached = (int)parsed;
        }
    }
    return cached;
}

/* Loading remains 30fps by default. Set loading-frame-ms.txt=16 to test a
 * 60fps first-paint without also forcing deep-idle animation to stay hot. */
static int browser_loading_frame_ms(void)
{
    static int cached = 33;
    static long long last_read_ms;

    if (now_ms() - last_read_ms >= 5000) {
        char buf[16];
        const char *src = NULL;
        last_read_ms = now_ms();
        if (read_config_text(LOG_DIR "/loading-frame-ms.txt",
                    "data/loading-frame-ms.txt", buf, sizeof(buf), &src)) {
            char *end = NULL;
            long parsed = strtol(buf, &end, 10);
            if (end != buf && parsed >= 16 && parsed <= 100) {
                cached = (int)parsed;
            }
        }
    }
    return cached;
}

/* all-frame-ms.txt is the explicit full-session override requested for b93.
 * 16 means loading, active, idle and deep idle all run at roughly 60fps. It is
 * off by default because sustained 60fps removes the proven idle safety band. */
static int browser_all_frame_ms(void)
{
    static int cached;
    static long long last_read_ms;

    if (now_ms() - last_read_ms >= 5000) {
        char buf[16];
        const char *src = NULL;
        last_read_ms = now_ms();
        if (read_config_text(LOG_DIR "/all-frame-ms.txt",
                    "data/all-frame-ms.txt", buf, sizeof(buf), &src)) {
            char *end = NULL;
            long parsed = strtol(buf, &end, 10);
            if (strcasecmp(buf, "off") == 0 || parsed == 0) {
                cached = 0;
            } else if (end != buf && parsed >= 16 && parsed <= 100) {
                cached = (int)parsed;
            }
        }
    }
    return cached;
}

static void browser_force_repaint(const char *reason)
{
    if (!g_webkit_view || !g_webkit_web_view_set_zoom_level_fn) {
        return;
    }
    g_webkit_web_view_set_zoom_level_fn(g_webkit_view,
            (double)g_browser_zoom_pct / 100.0 + 0.001);
    g_webkit_web_view_set_zoom_level_fn(g_webkit_view,
            (double)g_browser_zoom_pct / 100.0);
    app_log("GATE9_FORCE_REPAINT reason=%s zoom_pct=%d", reason, g_browser_zoom_pct);
}

static void browser_update_idle_pacing(app_state_t *state)
{
    int target_ms;
    const char *phase;
    int active_ms;
    int loading_ms;
    int all_ms;
    int idle_ms;

    if (!state || !state->browser_ready) {
        return;
    }

    active_ms = browser_active_frame_ms();
    loading_ms = browser_loading_frame_ms();
    all_ms = browser_all_frame_ms();
    idle_ms = active_ms * 3;
    if (idle_ms < 100) {
        idle_ms = 100;
    }

    if (all_ms > 0) {
        target_ms = all_ms;
        phase = "all-override";
    } else if (state->browser_load_in_progress) {
        /* b64: back to 30fps during load — the b63 5fps ceiling was the
         * wrong medicine (the burst is inside one frame; frame spacing
         * cannot split it). The lib's upload drain budget bounds it now. */
        target_ms = loading_ms;
        phase = "loading";
    } else if (state->browser_last_load_finish_ms > 0 &&
            now_ms() - state->browser_last_load_finish_ms > 60000 &&
            (state->browser_last_touch_ms <= 0 ||
             now_ms() - state->browser_last_touch_ms > 60000)) {
        /* b71/b96: deep idle. The quiet idle killer (b61 30min, E3 13min:
         * watchdog reset with healthy memory and zero GL errors) tracks
         * cumulative frame count — naver's ticker/ads keep 10fps alive
         * forever. The current WPE backend accepts at most 600ms dynamically,
         * so use that real ceiling (~1.7fps) while the page remains visible;
         * a touch restores the active rate on the next pacing tick. */
        target_ms = 600;
        phase = "deep-idle";
    } else if (state->browser_last_load_finish_ms > 0 &&
            now_ms() - state->browser_last_load_finish_ms > 10000 &&
            (state->browser_last_touch_ms <= 0 ||
             now_ms() - state->browser_last_touch_ms > 10000)) {
        target_ms = idle_ms;
        phase = "idle";
    } else {
        target_ms = active_ms;
        phase = "active";
    }

    if (target_ms == state->browser_pacing_ms) {
        return;
    }
    /* b83/b96: the b72 deep-idle page hide is removed by decision. Hiding
     * dropped the rendered tiles (black screen) and the touch wake never
     * fired (b80 loop rework x pacing state machine interaction). Deep
     * idle now only paces frames at 600ms (~1.7fps), the current backend's
     * dynamic ceiling; the page stays visible.
     * The memory governor's own hide path is unaffected. Trade-off
     * accepted knowingly: idle ad-refresh bursts return; cache-model=0
     * (b82) is the current defense against their I/O. */
    if (state->browser_idle_hidden) {
        /* One-time healing if a previous build left the page hidden. */
        state->browser_idle_hidden = false;
        if (!state->browser_page_suspended &&
                g_wpe_view_backend && g_wpe_view_backend_add_activity_state_fn) {
            g_wpe_view_backend_add_activity_state_fn(g_wpe_view_backend,
                    WPE_VIEW_ACTIVITY_STATE_VISIBLE);
            browser_force_repaint("idle-hide-removed");
        }
    }
    if (!write_wpe_pacing_file(target_ms, phase)) {
        /* Do not turn a missing shmem transport into a new fopen/log storm.
         * Keep the backend's last safe interval and retry only on phase change. */
        state->browser_pacing_ms = target_ms;
        app_log("GATE9_PACING min_frame_ms=%d phase=%s transport=ram-failed-static",
                target_ms, phase);
        return;
    }
    state->browser_pacing_ms = target_ms;
    app_log("GATE9_PACING min_frame_ms=%d phase=%s transport=ram",
            target_ms, phase);
}

/* b60: mid-session GL failure storms escalate to watchdog resets. On a
 * burst (>=25 new 0x505s inside 60s), rest the renderer 20s and resume; a
 * second storm within the session parks with a reboot notice. */
static void browser_check_storm(app_state_t *state)
{
    long long now;
    FILE *child_log;
    struct stat child_log_stat;
    long read_offset = 0;
    static char storm_buf[32768];
    size_t got;
    int fail_count = 0;
    const char *cursor;

    if (!state || !state->browser_ready || state->browser_engine_parked ||
            state->browser_poison_declared) {
        return;
    }

    now = now_ms();
    if (state->browser_storm_suspend_until_ms > 0) {
        if (now >= state->browser_storm_suspend_until_ms) {
            state->browser_storm_suspend_until_ms = 0;
            state->browser_drain_hold_until_ms = 0;
            browser_governor_resume_page(state, "drain-stopped");
            app_log("GATE9_STORM_REST_OVER resuming");
        }
        return;
    }
    if (state->browser_storm_window_start_ms > 0 &&
            now - state->browser_storm_window_start_ms < 5000) {
        return;
    }

    {
        char child_log_path[256];
        snprintf(child_log_path, sizeof(child_log_path),
                "%s/wpe-child-0-9.stderr.log", g_child_log_dir);
        child_log = fopen(child_log_path, "r");
    }
    if (!child_log) {
        return;
    }
    memset(&child_log_stat, 0, sizeof(child_log_stat));
    if (fstat(fileno(child_log), &child_log_stat) == 0 &&
            child_log_stat.st_size > (off_t)(sizeof(storm_buf) - 1)) {
        read_offset = (long)(child_log_stat.st_size -
                (off_t)(sizeof(storm_buf) - 1));
    }
    /* b77: the old negative SEEK_END was invalid while the child log was
     * smaller than 32767 bytes and emitted io-blk EINVAL/lseek noise every
     * storm check. Always seek to a valid absolute offset instead. */
    if (fseek(child_log, read_offset, SEEK_SET) != 0) {
        fclose(child_log);
        return;
    }
    got = fread(storm_buf, 1, sizeof(storm_buf) - 1, child_log);
    fclose(child_log);
    storm_buf[got] = 0;

    cursor = storm_buf;
    while ((cursor = strstr(cursor, "err=0x505")) != NULL) {
        fail_count++;
        cursor += 9;
    }

    if (state->browser_storm_window_start_ms <= 0 ||
            now - state->browser_storm_window_start_ms > 60000) {
        state->browser_storm_window_start_ms = now;
        state->browser_storm_window_base = fail_count;
        return;
    }

    if (fail_count - state->browser_storm_window_base >= 25) {
        state->browser_storm_count++;
        state->browser_storm_window_start_ms = 0;
        if (state->browser_storm_count >= 2) {
            state->browser_poison_declared = true;
            state->browser_drain_hold_until_ms = now + 600000;
            browser_governor_suspend_page(state, device_free_memory_mb());
            set_browser_status(state, "GPU unstable - REBOOT PHONE to fix");
            app_log("GATE9_STORM_PARKED storms=%d - reboot required",
                    state->browser_storm_count);
        } else {
            state->browser_storm_suspend_until_ms = now + 20000;
            state->browser_drain_hold_until_ms = now + 20000;
            browser_governor_suspend_page(state, device_free_memory_mb());
            set_browser_status(state, "GPU resting 20s...");
            app_log("GATE9_STORM_REST fails_in_window=%d",
                    fail_count - state->browser_storm_window_base);
        }
    }
}

static void browser_check_memory_guard(app_state_t *state)
{
    long long now;
    long long free_mb;
    long long prev_free_mb;
    long long drop_mb = 0;
    long long log_interval_ms;
    long long guard_delay_ms;
    const char *trip_reason = NULL;
    bool busy_grace;
    bool prev_set;

    if (!state || !state->browser_ready || state->browser_engine_parked ||
            state->browser_mem_guard_mb <= 0) {
        return;
    }

    now = now_ms();
    state->browser_last_memcheck_ms = now;

    free_mb = device_free_memory_mb();
    if (free_mb < 0) {
        return;
    }

    prev_free_mb = state->browser_prev_free_mb;
    prev_set = prev_free_mb > 0;
    if (prev_set && prev_free_mb > free_mb) {
        drop_mb = prev_free_mb - free_mb;
        if (drop_mb >= 40) {
            app_log("GATE8_MEM_DROP prev_mb=%lld now_mb=%lld drop_mb=%lld",
                    prev_free_mb, free_mb, drop_mb);
        }
    }

    /* b40: both kernel resets struck while system-wide free RAM was
     * draining at 1.5-2.5MB/s although every browser process stayed small.
     * Snapshot per-process memory while the drain is happening so the
     * post-mortem can name the consumer. Async, rate-limited, 2 rotations. */
    if ((drop_mb >= 15 || free_mb < 820) &&
            (state->browser_last_memdump_ms <= 0 ||
             now - state->browser_last_memdump_ms >= 30000)) {
        char dump_cmd[160];
        int dump_rc;
        state->browser_last_memdump_ms = now;
        snprintf(dump_cmd, sizeof(dump_cmd),
                "pidin mem > data/logs/memdump-%d.txt 2>&1 &",
                state->browser_memdump_seq % 2);
        dump_rc = system(dump_cmd);
        app_log("GATE7_MEM_DRAIN_DUMP seq=%d drop_mb=%lld freemem_mb=%lld rc=%d",
                state->browser_memdump_seq % 2, drop_mb, free_mb, dump_rc);
        state->browser_memdump_seq++;
    }

    log_interval_ms = state->browser_load_in_progress ? 2000 : 10000;
    if (state->browser_last_memlog_ms <= 0 ||
            now - state->browser_last_memlog_ms >= log_interval_ms) {
        state->browser_last_memlog_ms = now;
        app_log("GATE7_MEM_WATCH freemem_mb=%lld guard_mb=%d mode=%s loading=%d url=%s",
                free_mb,
                state->browser_mem_guard_mb,
                browser_mode_name(state->browser_mode),
                state->browser_load_in_progress ? 1 : 0,
                state->browser_committed_url[0] ? state->browser_committed_url : "(none)");
    }

    browser_run_memory_governor(state, free_mb, now);
    browser_run_drain_watchdog(state, free_mb, now);

    busy_grace = state->browser_load_in_progress || state->browser_editor_active ||
        (state->browser_last_load_finish_ms > 0 &&
         now - state->browser_last_load_finish_ms < BROWSER_GOV_POST_LOAD_GRACE_MS);
    guard_delay_ms = busy_grace ? BROWSER_MEM_GUARD_BUSY_DEBOUNCE_MS :
        BROWSER_MEM_GUARD_DEBOUNCE_MS;

    if (free_mb < BROWSER_MEM_GUARD_EMERGENCY_MB) {
        trip_reason = "emergency-floor";
    } else if (free_mb < state->browser_mem_guard_mb) {
        if (state->browser_mem_guard_low_since_ms <= 0) {
            state->browser_mem_guard_low_since_ms = now;
            state->browser_mem_guard_lowest_mb = free_mb;
            app_log("GATE7_MEM_GUARD_PENDING freemem_mb=%lld guard_mb=%d delay_ms=%lld busy=%d loading=%d editor=%d",
                    free_mb, state->browser_mem_guard_mb, guard_delay_ms,
                    busy_grace ? 1 : 0,
                    state->browser_load_in_progress ? 1 : 0,
                    state->browser_editor_active ? 1 : 0);
        } else if (free_mb < state->browser_mem_guard_lowest_mb) {
            state->browser_mem_guard_lowest_mb = free_mb;
        }
        if (now - state->browser_mem_guard_low_since_ms >= guard_delay_ms) {
            trip_reason = "configured-sustained";
        }
    } else {
        if (state->browser_mem_guard_low_since_ms > 0) {
            app_log("GATE7_MEM_GUARD_RECOVERED freemem_mb=%lld guard_mb=%d low_ms=%lld lowest_mb=%lld",
                    free_mb, state->browser_mem_guard_mb,
                    now - state->browser_mem_guard_low_since_ms,
                    state->browser_mem_guard_lowest_mb);
        }
        state->browser_mem_guard_low_since_ms = 0;
        state->browser_mem_guard_lowest_mb = 0;
    }

    /* A large one-sample drop during modern page hydration is not itself a
     * reason to kill the renderer. Keep it diagnostic unless it also crosses
     * the emergency floor above. */
    if (!trip_reason && prev_set && drop_mb >= 100) {
        app_log("GATE7_MEM_BURST_OBSERVED drop_mb=%lld freemem_mb=%lld action=debounce",
                drop_mb, free_mb);
    }

    if (!trip_reason) {
        state->browser_prev_free_mb = free_mb;
        return;
    }

    if (state->browser_last_mem_guard_trip_ms > 0 &&
            now - state->browser_last_mem_guard_trip_ms < BROWSER_MEM_GUARD_RETRIP_MS) {
        state->browser_prev_free_mb = free_mb;
        return;
    }
    state->browser_last_mem_guard_trip_ms = now;
    state->browser_prev_free_mb = free_mb;
    state->browser_mem_guard_low_since_ms = 0;
    state->browser_mem_guard_lowest_mb = 0;

    app_log("GATE7_MEM_GUARD_TRIP reason=%s freemem_mb=%lld guard_mb=%d mode=%s url=%s",
            trip_reason,
            free_mb,
            state->browser_mem_guard_mb,
            browser_mode_name(state->browser_mode),
            state->browser_committed_url[0] ? state->browser_committed_url : "(none)");

    if (g_webkit_view && g_webkit_web_view_terminate_web_process_fn) {
        /* The web-process-terminated callback performs the safe-mode reload. */
        g_webkit_web_view_terminate_web_process_fn(g_webkit_view);
        app_log("GATE7_WEB_PROCESS_TERMINATE_REQUESTED");
    } else {
        browser_recover_after_web_process_death("memory-guard");
    }
}

/* b85: stdout console forwarding can emit hundreds of identical lines per
 * second on modern pages. Disable that path and retain one representative
 * console message per second in the buffered app log. */
static int webkit_console_message_cb(void *web_view, void *message, void *user_data)
{
    long long now = now_ms();
    const char *text = g_webkit_console_message_get_text_fn ?
        g_webkit_console_message_get_text_fn(message) : NULL;
    const char *source = g_webkit_console_message_get_source_id_fn ?
        g_webkit_console_message_get_source_id_fn(message) : NULL;
    unsigned int line = g_webkit_console_message_get_line_fn ?
        g_webkit_console_message_get_line_fn(message) : 0;
    int level = g_webkit_console_message_get_level_fn ?
        g_webkit_console_message_get_level_fn(message) : -1;
    int active = 0;
    int ok = 0;
    char kind[16] = "none";

    (void)web_view;
    (void)user_data;
    if (text && strncmp(text, "BB10_INPUT_FOCUS ", 17) == 0 &&
            sscanf(text, "BB10_INPUT_FOCUS active=%d kind=%15s", &active, kind) >= 2) {
        bool was_active = g_state.browser_editor_active;
        bool was_rich = g_state.browser_editor_rich;
        g_state.browser_editor_active = active != 0;
        g_state.browser_editor_rich = active != 0 && strcmp(kind, "rich") == 0;
        if (g_state.browser_editor_active) {
            g_state.browser_editor_last_activity_ms = now;
            g_state.browser_governor_interaction_grace_until_ms =
                now + BROWSER_GOV_INTERACTION_GRACE_MS;
        }
        if (was_active != g_state.browser_editor_active ||
                was_rich != g_state.browser_editor_rich) {
            app_log("GATE9_INPUT_FOCUS active=%d rich=%d native_ime=%d message=%.*s",
                    g_state.browser_editor_active ? 1 : 0,
                    g_state.browser_editor_rich ? 1 : 0,
                    g_native_input_context_focused ? 1 : 0,
                    220, text);
        }
        return 1;
    }
    if (text && strncmp(text, "BB10_INPUT_RESULT ", 18) == 0) {
        const char *ok_text = strstr(text, " ok=");
        if (ok_text) {
            ok = atoi(ok_text + 4);
        }
        if (ok) {
            g_state.browser_editor_active = true;
            g_state.browser_editor_last_activity_ms = now;
            g_state.browser_governor_interaction_grace_until_ms =
                now + BROWSER_GOV_INTERACTION_GRACE_MS;
        }
        if (g_input_result_last_log_ms <= 0 ||
                now - g_input_result_last_log_ms >= 1000) {
            app_log("GATE9_INPUT_RESULT_1HZ suppressed=%u message=%.*s",
                    g_input_result_suppressed, 300, text);
            g_input_result_last_log_ms = now;
            g_input_result_suppressed = 0;
        } else {
            g_input_result_suppressed++;
        }
        return 1;
    }
    if (g_console_last_log_ms > 0 && now - g_console_last_log_ms < 1000) {
        g_console_suppressed++;
        return 1;
    }

    app_log("GATE6_CONSOLE_1HZ level=%d source=%s line=%u suppressed=%u message=%.*s",
            level, source ? source : "(unknown)", line,
            g_console_suppressed, 360, text ? text : "(empty)");
    g_console_last_log_ms = now;
    g_console_suppressed = 0;
    return 1;
}

#define BROWSER_FILE_CHOOSER_MAX_FILES 8
#define BROWSER_FILE_CHOOSER_PATH_MAX 1024

static int browser_file_chooser_collect_paths(const char *data,
        char paths[BROWSER_FILE_CHOOSER_MAX_FILES][BROWSER_FILE_CHOOSER_PATH_MAX],
        int capacity)
{
    const char *cursor;
    int count = 0;

    if (!data || !data[0] || capacity <= 0) {
        return 0;
    }
    cursor = data;
    while (count < capacity) {
        const char *uri = strstr(cursor, "file://");
        const char *plain = strstr(cursor, "/accounts/");
        const char *start;
        const char *end;

        if (uri && (!plain || uri <= plain)) {
            char encoded[BROWSER_FILE_CHOOSER_PATH_MAX];
            char *decoded;
            size_t length;

            start = uri;
            end = start;
            while (*end && *end != '"' && *end != '\'' && *end != ',' &&
                    *end != ']' && *end != '\r' && *end != '\n' && *end != ' ') {
                ++end;
            }
            length = (size_t)(end - start);
            if (length >= sizeof(encoded)) {
                length = sizeof(encoded) - 1;
            }
            memcpy(encoded, start, length);
            encoded[length] = '\0';
            decoded = navigator_invoke_uri_to_local_path(encoded);
            if (decoded && decoded[0]) {
                snprintf(paths[count], BROWSER_FILE_CHOOSER_PATH_MAX, "%s", decoded);
                ++count;
            }
            if (decoded) {
                bps_free(decoded);
            }
            cursor = *end ? end + 1 : end;
        } else if (plain) {
            size_t length;
            start = plain;
            end = start;
            while (*end && *end != '"' && *end != '\'' && *end != ',' &&
                    *end != ']' && *end != '\r' && *end != '\n') {
                ++end;
            }
            length = (size_t)(end - start);
            if (length >= BROWSER_FILE_CHOOSER_PATH_MAX) {
                length = BROWSER_FILE_CHOOSER_PATH_MAX - 1;
            }
            memcpy(paths[count], start, length);
            paths[count][length] = '\0';
            ++count;
            cursor = *end ? end + 1 : end;
        } else {
            break;
        }
        if (!*cursor) {
            break;
        }
    }
    return count;
}

static int webkit_run_file_chooser_cb(void *web_view, void *request, void *user_data)
{
    navigator_invoke_invocation_t *invocation = NULL;
    const char * const *mime_types = NULL;
    const char *first_mime = "(any)";
    int multiple = 0;
    int rc;

    (void)web_view;
    (void)user_data;
    if (!request || !g_webkit_file_chooser_request_select_files_fn ||
            !g_webkit_file_chooser_request_cancel_fn) {
        app_log("GATE9_FILE_CHOOSER unavailable request=%p select=%p cancel=%p",
                request,
                (void *)g_webkit_file_chooser_request_select_files_fn,
                (void *)g_webkit_file_chooser_request_cancel_fn);
        return 0;
    }
    if (g_webkit_file_chooser_request) {
        g_webkit_file_chooser_request_cancel_fn(g_webkit_file_chooser_request);
        g_object_unref(g_webkit_file_chooser_request);
        g_webkit_file_chooser_request = NULL;
    }
    if (g_webkit_file_chooser_request_get_mime_types_fn) {
        mime_types = g_webkit_file_chooser_request_get_mime_types_fn(request);
        if (mime_types && mime_types[0]) {
            first_mime = mime_types[0];
        }
    }
    if (g_webkit_file_chooser_request_get_select_multiple_fn) {
        multiple = g_webkit_file_chooser_request_get_select_multiple_fn(request);
    }
    g_webkit_file_chooser_request = g_object_ref(request);

    rc = navigator_invoke_invocation_create(&invocation);
    if (rc == BPS_SUCCESS && invocation) {
        navigator_invoke_invocation_set_target(invocation, "sys.filepicker.target");
        navigator_invoke_invocation_set_action(invocation, "bb.action.OPEN");
        navigator_invoke_invocation_set_type(invocation,
                "application/vnd.blackberry.file_picker");
        rc = navigator_invoke_invocation_send(invocation);
        navigator_invoke_invocation_destroy(invocation);
    }
    app_log("GATE9_FILE_CHOOSER_OPEN rc=%d errno=%d multiple=%d mime=%s",
            rc, errno, multiple ? 1 : 0, first_mime);
    if (rc != BPS_SUCCESS) {
        g_webkit_file_chooser_request_cancel_fn(g_webkit_file_chooser_request);
        g_object_unref(g_webkit_file_chooser_request);
        g_webkit_file_chooser_request = NULL;
        set_browser_status(&g_state, "File picker unavailable");
        return 1;
    }
    set_browser_status(&g_state, "Choose a file...");
    browser_governor_suspend_page(&g_state, device_free_memory_mb());
    return 1;
}

static bool browser_handle_file_picker_event(bps_event_t *event)
{
    const char *reason;
    const char *data_type;
    const char *data;
    char paths[BROWSER_FILE_CHOOSER_MAX_FILES][BROWSER_FILE_CHOOSER_PATH_MAX];
    const char *selected[BROWSER_FILE_CHOOSER_MAX_FILES + 1];
    int count;
    int i;
    int allow_multiple = 0;

    if (!g_webkit_file_chooser_request || !event) {
        return false;
    }
    reason = navigator_event_get_card_closed_reason(event);
    data_type = navigator_event_get_card_closed_data_type(event);
    data = navigator_event_get_card_closed_data(event);
    memset(paths, 0, sizeof(paths));
    count = browser_file_chooser_collect_paths(data, paths,
            BROWSER_FILE_CHOOSER_MAX_FILES);
    if (g_webkit_file_chooser_request_get_select_multiple_fn) {
        allow_multiple = g_webkit_file_chooser_request_get_select_multiple_fn(
                g_webkit_file_chooser_request);
    }
    if (!allow_multiple && count > 1) {
        count = 1;
    }
    if (count > 0) {
        for (i = 0; i < count; ++i) {
            selected[i] = paths[i];
        }
        selected[count] = NULL;
        g_webkit_file_chooser_request_select_files_fn(
                g_webkit_file_chooser_request, selected);
        set_browser_status(&g_state, "File selected");
    } else {
        g_webkit_file_chooser_request_cancel_fn(g_webkit_file_chooser_request);
        set_browser_status(&g_state, "File selection canceled");
    }
    app_log("GATE9_FILE_CHOOSER_CLOSE reason=%s type=%s selected=%d data=%.*s",
            reason ? reason : "(null)", data_type ? data_type : "(null)",
            count, 300, data ? data : "(null)");
    g_object_unref(g_webkit_file_chooser_request);
    g_webkit_file_chooser_request = NULL;
    browser_governor_resume_page(&g_state, "file-picker-closed");
    return true;
}

static void connect_webkit_load_diagnostics(void *view)
{
    char error[256];
    unsigned long console_signal_id = 0;

    if (!view) {
        return;
    }

    if (!g_signal_connect_data_fn) {
        g_gobject_handle = dlopen("libgobject-2.0.so.0", RTLD_NOW | RTLD_GLOBAL);
        if (!g_gobject_handle) {
            app_log("gobject dlopen failed error=%s", dlerror());
            return;
        }

        if (!resolve_jsc_symbol(g_gobject_handle, "g_signal_connect_data",
                    (void **)&g_signal_connect_data_fn, error, sizeof(error))) {
            app_log("gobject symbol failed %s", error);
            return;
        }
        app_log("gobject symbol ok g_signal_connect_data=%p",
                (void *)g_signal_connect_data_fn);
    }

    g_signal_connect_data_fn(view,
            "load-changed",
            (void *)webkit_load_changed_cb,
            NULL,
            NULL,
            0);
    g_signal_connect_data_fn(view,
            "notify::uri",
            (void *)webkit_uri_changed_cb,
            NULL,
            NULL,
            0);
    g_signal_connect_data_fn(view,
            "load-failed",
            (void *)webkit_load_failed_cb,
            NULL,
            NULL,
            0);
    g_signal_connect_data_fn(view,
            "load-failed-with-tls-errors",
            (void *)webkit_load_failed_with_tls_errors_cb,
            NULL,
            NULL,
            0);
    g_signal_connect_data_fn(view,
            "web-process-terminated",
            (void *)webkit_web_process_terminated_cb,
            NULL,
            NULL,
            0);
    if (g_webkit_file_chooser_request_select_files_fn &&
            g_webkit_file_chooser_request_cancel_fn) {
        unsigned long chooser_signal_id = g_signal_connect_data_fn(view,
                "run-file-chooser",
                (void *)webkit_run_file_chooser_cb,
                NULL,
                NULL,
                0);
        app_log("GATE9_FILE_CHOOSER connected=%d signal_id=%lu target=sys.filepicker.target",
                chooser_signal_id ? 1 : 0, chooser_signal_id);
    } else {
        app_log("GATE9_FILE_CHOOSER connected=0 reason=api-missing");
    }
    if (g_webkit_console_message_get_text_fn) {
        console_signal_id = g_signal_connect_data_fn(view,
                "console-message",
                (void *)webkit_console_message_cb,
                NULL,
                NULL,
                0);
        app_log("GATE6_CONSOLE_1HZ connected=%d signal_id=%lu interval_ms=1000",
                console_signal_id ? 1 : 0, console_signal_id);
    } else {
        app_log("GATE6_CONSOLE_1HZ unavailable reason=message-api-missing");
    }
    app_log("webkit load diagnostics connected view=%p", view);
}

static bool wait_for_webkit_title_contains(WebKitWebViewGetTitleFn get_title_fn,
        void *view,
        const char *needle,
        const char *reason,
        unsigned max_wait_passes,
        char *out_title,
        size_t out_title_size,
        unsigned *out_wait_pass)
{
    const char *title = NULL;
    unsigned wait_pass = 0;
    bool matched = false;

    if (out_title && out_title_size > 0) {
        out_title[0] = '\0';
    }

    for (wait_pass = 0; wait_pass < max_wait_passes; wait_pass++) {
        pump_glib_main_context(reason, 4);
        title = get_title_fn(view);
        if (title && out_title && out_title_size > 0) {
            snprintf(out_title, out_title_size, "%s", title);
        }
        if (title && strstr(title, needle)) {
            matched = true;
            break;
        }
        usleep(10000);
    }

    if (out_wait_pass) {
        *out_wait_pass = wait_pass;
    }

    app_log("wpe title wait reason=%s wait_pass=%u matched=%d needle=%s title=%s",
            reason ? reason : "unknown",
            wait_pass,
            matched ? 1 : 0,
            needle ? needle : "(null)",
            title ? title : "(null)");

    return matched;
}

static bool run_wpe_local_html_smoke(app_state_t *state, void *webkit_handle, void *wpe_handle,
        WPERendererHostCreateClientFn wpe_renderer_host_create_client_fn,
        WPERendererBackendEGLCreateFn wpe_renderer_backend_egl_create_fn,
        WPERendererBackendEGLDestroyFn wpe_renderer_backend_egl_destroy_fn,
        WPERendererBackendEGLGetNativeDisplayFn wpe_renderer_backend_egl_get_native_display_fn,
        WPERendererBackendEGLTargetCreateFn wpe_renderer_backend_egl_target_create_fn,
        WPERendererBackendEGLTargetDestroyFn wpe_renderer_backend_egl_target_destroy_fn,
        WPERendererBackendEGLTargetInitializeFn wpe_renderer_backend_egl_target_initialize_fn,
        WPERendererBackendEGLTargetGetNativeWindowFn wpe_renderer_backend_egl_target_get_native_window_fn)
{
    static const char *html =
        "<!doctype html>"
        "<meta charset='utf-8'>"
        "<title>BB10Browser Loading</title>"
        "<style>"
        "html,body{margin:0;background:#eef1f5;color:#27303a;font:26px 'Malgun Gothic',Arial,sans-serif;}"
        "main{padding:52px 36px;}"
        "h1{font-size:38px;margin:0 0 18px;color:#111820;}"
        "p{margin:12px 0;line-height:1.45;color:#59636f;}"
        ".bar{height:8px;margin-top:28px;background:#d7dde5;border-radius:4px;overflow:hidden;}"
        ".bar:after{content:'';display:block;width:42%;height:100%;background:#2f80ed;}"
        "</style>"
        "<main>"
        "<h1>BB10Browser</h1>"
        "<p>Loading page...</p><div class='bar'></div>"
        "</main>";
    WPEViewBackendCreateWithBackendInterfaceFn wpe_view_backend_create_with_backend_interface_fn = NULL;
    WPEViewBackendDestroyFn wpe_view_backend_destroy_fn = NULL;
    WPEViewBackendDispatchSetSizeFn wpe_view_backend_dispatch_set_size_fn = NULL;
    WPEViewBackendDispatchSetDeviceScaleFactorFn
        wpe_view_backend_dispatch_set_device_scale_factor_fn = NULL;
    WPEViewBackendAddActivityStateFn wpe_view_backend_add_activity_state_fn = NULL;
    WPEViewBackendDispatchPointerEventFn wpe_view_backend_dispatch_pointer_event_fn = NULL;
    WPEViewBackendDispatchAxisEventFn wpe_view_backend_dispatch_axis_event_fn = NULL;
    WPEViewBackendDispatchTouchEventFn wpe_view_backend_dispatch_touch_event_fn = NULL;
    WPEViewBackendDispatchKeyboardEventFn wpe_view_backend_dispatch_keyboard_event_fn = NULL;
    WebKitWebViewBackendNewFn webkit_web_view_backend_new_fn = NULL;
    WebKitWebContextNewFn webkit_web_context_new_fn = NULL;
    WebKitWebContextNewFn webkit_web_context_new_ephemeral_fn = NULL;
    WebKitWebContextSetTLSErrorsPolicyFn webkit_web_context_set_tls_errors_policy_fn = NULL;
    WebKitWebViewNewFn webkit_web_view_new_fn = NULL;
    WebKitWebViewNewWithContextFn webkit_web_view_new_with_context_fn = NULL;
    WebKitWebViewGetTypeFn webkit_web_view_get_type_fn = NULL;
    GObjectNewFn gobject_new_fn = NULL;
    WebKitWebViewLoadHTMLFn webkit_web_view_load_html_fn = NULL;
    WebKitWebViewLoadURIFn webkit_web_view_load_uri_fn = NULL;
    WebKitWebViewGetTitleFn webkit_web_view_get_title_fn = NULL;
    char local_title[128];
    char reset_title[128];
    char http_title[128];
    char https_title[128];
    char error[256];
    unsigned wait_pass = 0;
    uint32_t activity_state = WPE_VIEW_ACTIVITY_STATE_VISIBLE |
        WPE_VIEW_ACTIVITY_STATE_FOCUSED |
        WPE_VIEW_ACTIVITY_STATE_IN_WINDOW;

    app_log("wpe local html smoke start");

#define LOAD_LOCAL_WPE_SYMBOL(field, fn_type, exported_name) \
    do { \
        void *symbol = NULL; \
        if (!resolve_jsc_symbol(wpe_handle, exported_name, &symbol, error, sizeof(error))) { \
            set_wpe_status(state, false, "WPE_HTML_FAIL %s", error); \
            return false; \
        } \
        field = (fn_type)symbol; \
        app_log("libwpe symbol ok %s=%p", exported_name, symbol); \
    } while (0)

#define LOAD_LOCAL_WEBKIT_SYMBOL(field, fn_type, exported_name) \
    do { \
        void *symbol = NULL; \
        if (!resolve_jsc_symbol(webkit_handle, exported_name, &symbol, error, sizeof(error))) { \
            set_wpe_status(state, false, "WPE_HTML_FAIL %s", error); \
            return false; \
        } \
        field = (fn_type)symbol; \
        app_log("webkit symbol ok %s=%p", exported_name, symbol); \
    } while (0)

    LOAD_LOCAL_WPE_SYMBOL(wpe_view_backend_create_with_backend_interface_fn,
            WPEViewBackendCreateWithBackendInterfaceFn,
            "wpe_view_backend_create_with_backend_interface");
    LOAD_LOCAL_WPE_SYMBOL(wpe_view_backend_destroy_fn,
            WPEViewBackendDestroyFn,
            "wpe_view_backend_destroy");
    LOAD_LOCAL_WPE_SYMBOL(wpe_view_backend_dispatch_set_size_fn,
            WPEViewBackendDispatchSetSizeFn,
            "wpe_view_backend_dispatch_set_size");
    LOAD_LOCAL_WPE_SYMBOL(wpe_view_backend_dispatch_set_device_scale_factor_fn,
            WPEViewBackendDispatchSetDeviceScaleFactorFn,
            "wpe_view_backend_dispatch_set_device_scale_factor");
    LOAD_LOCAL_WPE_SYMBOL(wpe_view_backend_add_activity_state_fn,
            WPEViewBackendAddActivityStateFn,
            "wpe_view_backend_add_activity_state");
    LOAD_LOCAL_WPE_SYMBOL(wpe_view_backend_dispatch_pointer_event_fn,
            WPEViewBackendDispatchPointerEventFn,
            "wpe_view_backend_dispatch_pointer_event");
    LOAD_LOCAL_WPE_SYMBOL(wpe_view_backend_dispatch_axis_event_fn,
            WPEViewBackendDispatchAxisEventFn,
            "wpe_view_backend_dispatch_axis_event");
    LOAD_LOCAL_WPE_SYMBOL(wpe_view_backend_dispatch_touch_event_fn,
            WPEViewBackendDispatchTouchEventFn,
            "wpe_view_backend_dispatch_touch_event");
    if (resolve_jsc_symbol(wpe_handle, "wpe_view_backend_dispatch_keyboard_event",
                (void **)&wpe_view_backend_dispatch_keyboard_event_fn, error, sizeof(error))) {
        app_log("wpe symbol ok wpe_view_backend_dispatch_keyboard_event=%p",
                (void *)wpe_view_backend_dispatch_keyboard_event_fn);
    } else {
        app_log("wpe optional symbol missing %s", error);
    }

    LOAD_LOCAL_WEBKIT_SYMBOL(webkit_web_view_backend_new_fn,
            WebKitWebViewBackendNewFn,
            "webkit_web_view_backend_new");
    LOAD_LOCAL_WEBKIT_SYMBOL(webkit_web_context_new_fn,
            WebKitWebContextNewFn,
            "webkit_web_context_new");
    if (resolve_jsc_symbol(webkit_handle, "webkit_web_context_new_ephemeral",
                (void **)&webkit_web_context_new_ephemeral_fn, error, sizeof(error))) {
        app_log("webkit symbol ok webkit_web_context_new_ephemeral=%p",
                (void *)webkit_web_context_new_ephemeral_fn);
    } else {
        app_log("webkit optional symbol missing %s", error);
    }
    if (resolve_jsc_symbol(webkit_handle, "webkit_web_context_set_tls_errors_policy",
                (void **)&webkit_web_context_set_tls_errors_policy_fn, error, sizeof(error))) {
        app_log("webkit symbol ok webkit_web_context_set_tls_errors_policy=%p",
                (void *)webkit_web_context_set_tls_errors_policy_fn);
    } else {
        app_log("webkit optional symbol missing %s", error);
    }
    LOAD_LOCAL_WEBKIT_SYMBOL(webkit_web_view_new_fn,
            WebKitWebViewNewFn,
            "webkit_web_view_new");
    if (resolve_jsc_symbol(webkit_handle, "webkit_web_view_new_with_context",
                (void **)&webkit_web_view_new_with_context_fn, error, sizeof(error))) {
        app_log("webkit symbol ok webkit_web_view_new_with_context=%p api=legacy",
                (void *)webkit_web_view_new_with_context_fn);
    } else {
        app_log("GATE5_API2_VIEW_CONSTRUCTOR legacy_with_context=0 reason=%s", error);
        if (!g_gobject_handle) {
            g_gobject_handle = dlopen("libgobject-2.0.so.0", RTLD_NOW | RTLD_GLOBAL);
        }
        if (!resolve_jsc_symbol(webkit_handle, "webkit_web_view_get_type",
                    (void **)&webkit_web_view_get_type_fn, error, sizeof(error)) ||
                !g_gobject_handle ||
                !resolve_jsc_symbol(g_gobject_handle, "g_object_new",
                    (void **)&gobject_new_fn, error, sizeof(error))) {
            set_wpe_status(state, false, "WPE_HTML_FAIL API2 constructor unavailable: %s", error);
            return false;
        }
        app_log("GATE5_API2_VIEW_CONSTRUCTOR get_type=%p g_object_new=%p",
                (void *)webkit_web_view_get_type_fn, (void *)gobject_new_fn);
    }
    LOAD_LOCAL_WEBKIT_SYMBOL(webkit_web_view_load_html_fn,
            WebKitWebViewLoadHTMLFn,
            "webkit_web_view_load_html");
    LOAD_LOCAL_WEBKIT_SYMBOL(webkit_web_view_load_uri_fn,
            WebKitWebViewLoadURIFn,
            "webkit_web_view_load_uri");
    LOAD_LOCAL_WEBKIT_SYMBOL(webkit_web_view_get_title_fn,
            WebKitWebViewGetTitleFn,
            "webkit_web_view_get_title");

#undef LOAD_LOCAL_WEBKIT_SYMBOL
#undef LOAD_LOCAL_WPE_SYMBOL

    g_wpe_view_backend_dispatch_set_size_fn = wpe_view_backend_dispatch_set_size_fn;
    g_wpe_view_backend_dispatch_set_device_scale_factor_fn =
        wpe_view_backend_dispatch_set_device_scale_factor_fn;
    g_wpe_view_backend_dispatch_pointer_event_fn = wpe_view_backend_dispatch_pointer_event_fn;
    g_wpe_view_backend_dispatch_axis_event_fn = wpe_view_backend_dispatch_axis_event_fn;
    g_wpe_view_backend_dispatch_touch_event_fn = wpe_view_backend_dispatch_touch_event_fn;
    g_wpe_view_backend_dispatch_keyboard_event_fn = wpe_view_backend_dispatch_keyboard_event_fn;
    g_wpe_view_backend_add_activity_state_fn = wpe_view_backend_add_activity_state_fn;
    {
        void *remove_symbol = NULL;
        if (resolve_jsc_symbol(wpe_handle, "wpe_view_backend_remove_activity_state",
                    &remove_symbol, error, sizeof(error))) {
            g_wpe_view_backend_remove_activity_state_fn =
                (WPEViewBackendAddActivityStateFn)remove_symbol;
            app_log("libwpe optional symbol ok wpe_view_backend_remove_activity_state=%p",
                    remove_symbol);
        } else {
            app_log("libwpe optional symbol missing %s", error);
        }
    }
    g_webkit_web_view_load_html_fn = webkit_web_view_load_html_fn;
    g_webkit_web_view_load_uri_fn = webkit_web_view_load_uri_fn;
    g_webkit_web_view_get_title_fn = webkit_web_view_get_title_fn;

#define LOAD_OPTIONAL_WEBKIT_SYMBOL(field, fn_type, exported_name) \
    do { \
        void *symbol = NULL; \
        if (resolve_jsc_symbol(webkit_handle, exported_name, &symbol, error, sizeof(error))) { \
            field = (fn_type)symbol; \
            app_log("webkit optional symbol ok %s=%p", exported_name, symbol); \
        } else { \
            field = NULL; \
            app_log("webkit optional symbol missing %s", error); \
        } \
    } while (0)

    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_reload_fn,
            WebKitWebViewReloadFn,
            "webkit_web_view_reload");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_set_zoom_level_fn,
            WebKitWebViewSetZoomLevelFn,
            "webkit_web_view_set_zoom_level");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_go_back_fn,
            WebKitWebViewGoBackFn,
            "webkit_web_view_go_back");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_go_forward_fn,
            WebKitWebViewGoForwardFn,
            "webkit_web_view_go_forward");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_can_go_back_fn,
            WebKitWebViewCanGoBackFn,
            "webkit_web_view_can_go_back");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_can_go_forward_fn,
            WebKitWebViewCanGoForwardFn,
            "webkit_web_view_can_go_forward");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_get_settings_fn,
            WebKitWebViewGetSettingsFn,
            "webkit_web_view_get_settings");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_get_estimated_load_progress_fn,
            WebKitWebViewGetEstimatedLoadProgressFn,
            "webkit_web_view_get_estimated_load_progress");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_get_uri_fn,
            WebKitWebViewGetURIFn,
            "webkit_web_view_get_uri");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_download_uri_fn,
            WebKitWebViewDownloadURIFn,
            "webkit_web_view_download_uri");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_download_set_destination_fn,
            WebKitDownloadSetDestinationFn,
            "webkit_download_set_destination");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_download_set_allow_overwrite_fn,
            WebKitDownloadSetAllowOverwriteFn,
            "webkit_download_set_allow_overwrite");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_download_cancel_fn,
            WebKitDownloadCancelFn,
            "webkit_download_cancel");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_download_get_response_fn,
            WebKitDownloadGetResponseFn,
            "webkit_download_get_response");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_download_get_received_data_length_fn,
            WebKitDownloadGetReceivedDataLengthFn,
            "webkit_download_get_received_data_length");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_uri_response_get_uri_fn,
            WebKitURIResponseGetURIFn,
            "webkit_uri_response_get_uri");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_uri_response_get_content_length_fn,
            WebKitURIResponseGetContentLengthFn,
            "webkit_uri_response_get_content_length");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_uri_response_get_status_code_fn,
            WebKitURIResponseGetStatusCodeFn,
            "webkit_uri_response_get_status_code");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_get_user_content_manager_fn,
            WebKitWebViewGetUserContentManagerFn,
            "webkit_web_view_get_user_content_manager");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_user_style_sheet_new_fn,
            WebKitUserStyleSheetNewFn,
            "webkit_user_style_sheet_new");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_user_style_sheet_unref_fn,
            WebKitUserStyleSheetUnrefFn,
            "webkit_user_style_sheet_unref");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_user_content_manager_add_style_sheet_fn,
            WebKitUserContentManagerAddStyleSheetFn,
            "webkit_user_content_manager_add_style_sheet");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_user_script_new_fn,
            WebKitUserScriptNewFn,
            "webkit_user_script_new");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_user_script_unref_fn,
            WebKitUserScriptUnrefFn,
            "webkit_user_script_unref");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_user_content_manager_add_script_fn,
            WebKitUserContentManagerAddScriptFn,
            "webkit_user_content_manager_add_script");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_user_content_filter_store_new_fn,
            WebKitUserContentFilterStoreNewFn,
            "webkit_user_content_filter_store_new");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_user_content_filter_store_load_fn,
            WebKitUserContentFilterStoreLoadFn,
            "webkit_user_content_filter_store_load");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_user_content_filter_store_load_finish_fn,
            WebKitUserContentFilterStoreLoadFinishFn,
            "webkit_user_content_filter_store_load_finish");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_user_content_filter_store_save_from_file_fn,
            WebKitUserContentFilterStoreSaveFromFileFn,
            "webkit_user_content_filter_store_save_from_file");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_user_content_filter_store_save_from_file_finish_fn,
            WebKitUserContentFilterStoreSaveFromFileFinishFn,
            "webkit_user_content_filter_store_save_from_file_finish");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_user_content_manager_add_filter_fn,
            WebKitUserContentManagerAddFilterFn,
            "webkit_user_content_manager_add_filter");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_user_content_filter_unref_fn,
            WebKitUserContentFilterUnrefFn,
            "webkit_user_content_filter_unref");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_user_agent_fn,
            WebKitSettingsSetUserAgentFn,
            "webkit_settings_set_user_agent");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_enable_javascript_fn,
            WebKitSettingsSetBoolFn,
            "webkit_settings_set_enable_javascript");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_javascript_can_open_windows_automatically_fn,
            WebKitSettingsSetBoolFn,
            "webkit_settings_set_javascript_can_open_windows_automatically");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_enable_webgl_fn,
            WebKitSettingsSetBoolFn,
            "webkit_settings_set_enable_webgl");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_enable_webaudio_fn,
            WebKitSettingsSetBoolFn,
            "webkit_settings_set_enable_webaudio");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_enable_media_stream_fn,
            WebKitSettingsSetBoolFn,
            "webkit_settings_set_enable_media_stream");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_enable_mediasource_fn,
            WebKitSettingsSetBoolFn,
            "webkit_settings_set_enable_mediasource");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_enable_accelerated_2d_canvas_fn,
            WebKitSettingsSetBoolFn,
            "webkit_settings_set_enable_accelerated_2d_canvas");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_enable_html5_database_fn,
            WebKitSettingsSetBoolFn,
            "webkit_settings_set_enable_html5_database");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_enable_html5_local_storage_fn,
            WebKitSettingsSetBoolFn,
            "webkit_settings_set_enable_html5_local_storage");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_enable_offline_web_application_cache_fn,
            WebKitSettingsSetBoolFn,
            "webkit_settings_set_enable_offline_web_application_cache");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_enable_page_cache_fn,
            WebKitSettingsSetBoolFn,
            "webkit_settings_set_enable_page_cache");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_enable_developer_extras_fn,
            WebKitSettingsSetBoolFn,
            "webkit_settings_set_enable_developer_extras");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_settings_set_enable_write_console_messages_to_stdout_fn,
            WebKitSettingsSetBoolFn,
            "webkit_settings_set_enable_write_console_messages_to_stdout");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_context_set_cache_model_fn,
            WebKitWebContextSetCacheModelFn,
            "webkit_web_context_set_cache_model");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_context_set_preferred_languages_fn,
            WebKitWebContextSetPreferredLanguagesFn,
            "webkit_web_context_set_preferred_languages");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_context_clear_cache_fn,
            WebKitWebContextClearCacheFn,
            "webkit_web_context_clear_cache");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_context_prefetch_dns_fn,
            WebKitWebContextPrefetchDNSFn,
            "webkit_web_context_prefetch_dns");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_network_session_get_default_fn,
            WebKitNetworkSessionGetDefaultFn,
            "webkit_network_session_get_default");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_network_session_get_cookie_manager_fn,
            WebKitNetworkSessionGetCookieManagerFn,
            "webkit_network_session_get_cookie_manager");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_network_session_prefetch_dns_fn,
            WebKitNetworkSessionPrefetchDNSFn,
            "webkit_network_session_prefetch_dns");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_cookie_manager_set_persistent_storage_fn,
            WebKitCookieManagerSetPersistentStorageFn,
            "webkit_cookie_manager_set_persistent_storage");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_terminate_web_process_fn,
            WebKitWebViewTerminateWebProcessFn,
            "webkit_web_view_terminate_web_process");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_input_method_context_get_type_fn,
            WebKitInputMethodContextGetTypeFn,
            "webkit_input_method_context_get_type");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_set_input_method_context_fn,
            WebKitWebViewSetInputMethodContextFn,
            "webkit_web_view_set_input_method_context");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_input_method_underline_new_fn,
            WebKitInputMethodUnderlineNewFn,
            "webkit_input_method_underline_new");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_run_javascript_fn,
            WebKitWebViewRunJavascriptFn,
            "webkit_web_view_run_javascript");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_run_javascript_finish_fn,
            WebKitWebViewRunJavascriptFinishFn,
            "webkit_web_view_run_javascript_finish");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_javascript_result_get_js_value_fn,
            WebKitJavascriptResultGetJSValueFn,
            "webkit_javascript_result_get_js_value");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_javascript_result_unref_fn,
            WebKitJavascriptResultUnrefFn,
            "webkit_javascript_result_unref");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_evaluate_javascript_fn,
            WebKitWebViewEvaluateJavascriptFn,
            "webkit_web_view_evaluate_javascript");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_web_view_evaluate_javascript_finish_fn,
            WebKitWebViewEvaluateJavascriptFinishFn,
            "webkit_web_view_evaluate_javascript_finish");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_jsc_value_to_string_fn,
            JSCValueToStringFn,
            "jsc_value_to_string");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_console_message_get_text_fn,
            WebKitConsoleMessageGetTextFn,
            "webkit_console_message_get_text");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_console_message_get_source_id_fn,
            WebKitConsoleMessageGetSourceIdFn,
            "webkit_console_message_get_source_id");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_console_message_get_line_fn,
            WebKitConsoleMessageGetLineFn,
            "webkit_console_message_get_line");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_console_message_get_level_fn,
            WebKitConsoleMessageGetLevelFn,
            "webkit_console_message_get_level");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_file_chooser_request_get_mime_types_fn,
            WebKitFileChooserRequestGetMimeTypesFn,
            "webkit_file_chooser_request_get_mime_types");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_file_chooser_request_get_select_multiple_fn,
            WebKitFileChooserRequestGetSelectMultipleFn,
            "webkit_file_chooser_request_get_select_multiple");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_file_chooser_request_select_files_fn,
            WebKitFileChooserRequestSelectFilesFn,
            "webkit_file_chooser_request_select_files");
    LOAD_OPTIONAL_WEBKIT_SYMBOL(g_webkit_file_chooser_request_cancel_fn,
            WebKitFileChooserRequestCancelFn,
            "webkit_file_chooser_request_cancel");

#undef LOAD_OPTIONAL_WEBKIT_SYMBOL

    if ((!g_webkit_web_view_run_javascript_fn ||
                !g_webkit_web_view_run_javascript_finish_fn ||
                !g_webkit_javascript_result_get_js_value_fn) &&
            g_webkit_web_view_evaluate_javascript_fn &&
            g_webkit_web_view_evaluate_javascript_finish_fn) {
        g_webkit_web_view_run_javascript_fn = browser_evaluate_javascript_adapter;
        g_webkit_web_view_run_javascript_finish_fn =
            browser_evaluate_javascript_finish_adapter;
        g_webkit_javascript_result_get_js_value_fn =
            browser_evaluate_javascript_value_adapter;
        g_webkit_javascript_result_unref_fn =
            browser_evaluate_javascript_unref_adapter;
        app_log("GATE5_API2_JAVASCRIPT_ADAPTER enabled=1 evaluate=%p finish=%p",
                (void *)g_webkit_web_view_evaluate_javascript_fn,
                (void *)g_webkit_web_view_evaluate_javascript_finish_fn);
    } else {
        app_log("GATE5_API2_JAVASCRIPT_ADAPTER enabled=0 legacy=%d evaluate=%p finish=%p",
                g_webkit_web_view_run_javascript_fn &&
                g_webkit_web_view_run_javascript_finish_fn ? 1 : 0,
                (void *)g_webkit_web_view_evaluate_javascript_fn,
                (void *)g_webkit_web_view_evaluate_javascript_finish_fn);
    }

    if (resolve_jsc_symbol(RTLD_DEFAULT, "g_file_new_for_path",
                (void **)&g_file_new_for_path_fn, error, sizeof(error))) {
        app_log("gio optional symbol ok g_file_new_for_path=%p",
                (void *)g_file_new_for_path_fn);
    } else {
        g_file_new_for_path_fn = NULL;
        app_log("gio optional symbol missing %s", error);
    }

    ensure_glib_iteration_symbol();
    g_wpe_renderer_host_create_client_fn = wpe_renderer_host_create_client_fn;
    g_wpe_renderer_backend_egl_create_fn = wpe_renderer_backend_egl_create_fn;
    g_wpe_renderer_backend_egl_destroy_fn = wpe_renderer_backend_egl_destroy_fn;
    g_wpe_renderer_backend_egl_get_native_display_fn = wpe_renderer_backend_egl_get_native_display_fn;
    g_wpe_renderer_backend_egl_target_create_fn = wpe_renderer_backend_egl_target_create_fn;
    g_wpe_renderer_backend_egl_target_destroy_fn = wpe_renderer_backend_egl_target_destroy_fn;
    g_wpe_renderer_backend_egl_target_initialize_fn = wpe_renderer_backend_egl_target_initialize_fn;
    g_wpe_renderer_backend_egl_target_get_native_window_fn = wpe_renderer_backend_egl_target_get_native_window_fn;

    state->browser_profile = 0;
    state->browser_view_width = browser_profile_size(0);
    state->browser_view_height = browser_profile_height(0);
    g_wpe_html_smoke.renderer_fd = -1;
    g_wpe_html_smoke.width = (uint32_t)state->browser_view_width;
    g_wpe_html_smoke.height = (uint32_t)state->browser_view_height;
    app_log("wpe html renderer host client deferred");

    g_wpe_view_backend = wpe_view_backend_create_with_backend_interface_fn(
            &g_bb10_wpe_view_backend_interface, &g_wpe_html_smoke);
    if (!g_wpe_view_backend) {
        close(g_wpe_html_smoke.renderer_fd);
        g_wpe_html_smoke.renderer_fd = -1;
        set_wpe_status(state, false, "WPE_HTML_FAIL wpe_view_backend_create returned NULL");
        return false;
    }
    app_log("wpe html view backend=%p", g_wpe_view_backend);

    wpe_view_backend_dispatch_set_device_scale_factor_fn(g_wpe_view_backend,
            g_device_scale_factor);
    wpe_view_backend_dispatch_set_size_fn(g_wpe_view_backend,
            (uint32_t)state->browser_view_width,
            (uint32_t)state->browser_view_height);
    app_log("GATE9_DEVICE_SCALE_APPLIED factor=%.2f size=%dx%d",
            (double)g_device_scale_factor,
            state->browser_view_width,
            state->browser_view_height);
    wpe_view_backend_add_activity_state_fn(g_wpe_view_backend, activity_state);
    app_log("wpe html activity set flags=%u", activity_state);

    g_webkit_view_backend = webkit_web_view_backend_new_fn(g_wpe_view_backend, NULL, NULL);
    if (!g_webkit_view_backend) {
        wpe_view_backend_destroy_fn(g_wpe_view_backend);
        g_wpe_view_backend = NULL;
        close(g_wpe_html_smoke.renderer_fd);
        g_wpe_html_smoke.renderer_fd = -1;
        set_wpe_status(state, false, "WPE_HTML_FAIL webkit_web_view_backend_new returned NULL");
        return false;
    }
    app_log("wpe html webkit backend=%p", g_webkit_view_backend);

    app_log("wpe html context create call mode=default optional_ephemeral=%p",
            (void *)webkit_web_context_new_ephemeral_fn);
    {
        /* Let the WebProcess trim its own memory (caches, GC, compositor
         * texture pool) against the budget, but never let the pressure
         * handler KILL the process: the fresh QNX memoryFootprint counts
         * lazy VA reservations too, so absolute readings can exceed the
         * budget from the start. Trims scale with the reading; the kill
         * switch would fire instantly. kill_threshold=0 disables it. */
        WebKitMemoryPressureSettingsNewFn mps_new_fn = NULL;
        WebKitMemoryPressureSettingsSetMemoryLimitFn mps_set_limit_fn = NULL;
        WebKitMemoryPressureSettingsSetDoubleFn mps_set_kill_fn = NULL;
        WebKitMemoryPressureSettingsSetDoubleFn mps_set_poll_fn = NULL;
        WebKitWebContextGetTypeFn context_get_type_fn = NULL;
        GObjectNewFn gobject_new_fn = NULL;

        if (!g_gobject_handle) {
            g_gobject_handle = dlopen("libgobject-2.0.so.0", RTLD_NOW | RTLD_GLOBAL);
        }
        if (resolve_jsc_symbol(webkit_handle, "webkit_memory_pressure_settings_new",
                    (void **)&mps_new_fn, error, sizeof(error)) &&
                resolve_jsc_symbol(webkit_handle, "webkit_memory_pressure_settings_set_memory_limit",
                    (void **)&mps_set_limit_fn, error, sizeof(error)) &&
                resolve_jsc_symbol(webkit_handle, "webkit_web_context_get_type",
                    (void **)&context_get_type_fn, error, sizeof(error)) &&
                g_gobject_handle &&
                resolve_jsc_symbol(g_gobject_handle, "g_object_new",
                    (void **)&gobject_new_fn, error, sizeof(error))) {
            void *pressure_settings = mps_new_fn();

            if (pressure_settings) {
                int kill_disabled = 0;
                int poll_set = 0;
                int limit_mb = BROWSER_WEBPROC_MEM_LIMIT_MB;
                char limit_buf[32];
                const char *limit_source = NULL;

                /* The budget must sit ABOVE the normal working set: with a
                 * too-small budget the handler enters permanent critical
                 * pressure and thrashes GC/texture churn from first paint
                 * (b29/b31 died faster than the blind builds). Tunable via
                 * config so calibration needs no rebuild. */
                if (read_config_text(LOG_DIR "/mem-limit-mb.txt", "data/mem-limit-mb.txt",
                            limit_buf, sizeof(limit_buf), &limit_source)) {
                    char *end = NULL;
                    long parsed = strtol(limit_buf, &end, 10);
                    if (end != limit_buf && parsed >= 128 && parsed <= 1536) {
                        limit_mb = (int)parsed;
                    }
                }

                mps_set_limit_fn(pressure_settings, (unsigned int)limit_mb);
                if (resolve_jsc_symbol(webkit_handle,
                            "webkit_memory_pressure_settings_set_kill_threshold",
                            (void **)&mps_set_kill_fn, error, sizeof(error))) {
                    mps_set_kill_fn(pressure_settings, 0.0);
                    kill_disabled = 1;
                }
                if (resolve_jsc_symbol(webkit_handle,
                            "webkit_memory_pressure_settings_set_poll_interval",
                            (void **)&mps_set_poll_fn, error, sizeof(error))) {
                    mps_set_poll_fn(pressure_settings, 30.0);
                    poll_set = 1;
                }
                g_webkit_context = gobject_new_fn(context_get_type_fn(),
                        "memory-pressure-settings", pressure_settings, NULL);
                app_log("GATE7_MEMPRESSURE_CONTEXT limit_mb=%d kill_disabled=%d poll_30s=%d context=%p",
                        limit_mb, kill_disabled, poll_set,
                        g_webkit_context);
            } else {
                app_log("GATE7_MEMPRESSURE_UNAVAILABLE reason=settings-new-null");
            }
        } else {
            app_log("GATE7_MEMPRESSURE_UNAVAILABLE reason=%s", error);
        }
    }
    if (!g_webkit_context) {
        g_webkit_context = webkit_web_context_new_fn();
    }
    if (!g_webkit_context) {
        set_wpe_status(state, false, "WPE_HTML_FAIL webkit_web_context_new returned NULL");
        return false;
    }
    app_log("wpe html context=%p", g_webkit_context);
    browser_configure_language_and_cookies();
    g_browser_cache_model = browser_configured_cache_model();
    if (g_webkit_web_context_set_cache_model_fn) {
        g_webkit_web_context_set_cache_model_fn(g_webkit_context, g_browser_cache_model);
        app_log("GATE6_CACHE_MODEL_SET model=%d name=%s source=%s persistent_website_data=1 remote_resource_cache=%s",
                g_browser_cache_model,
                browser_cache_model_name(g_browser_cache_model),
                g_browser_cache_model_source,
                g_browser_cache_model == 0 ? "off" : "on");
    } else {
        app_log("GATE5_CACHE_MODEL_UNAVAILABLE requested=%d/%s",
                g_browser_cache_model,
                browser_cache_model_name(g_browser_cache_model));
    }
    if (webkit_web_context_set_tls_errors_policy_fn) {
        webkit_web_context_set_tls_errors_policy_fn(g_webkit_context, 0);
        app_log("wpe html tls errors policy set to ignore value=0");
    }
    browser_prefetch_configured_dns();

    app_log("wpe html view create call backend=%p context=%p api=%s",
            g_webkit_view_backend, g_webkit_context,
            webkit_web_view_new_with_context_fn ? "legacy-with-context" : "api2-gobject");
    if (webkit_web_view_new_with_context_fn) {
        g_webkit_view = webkit_web_view_new_with_context_fn(
                g_webkit_view_backend, g_webkit_context);
    } else if (webkit_web_view_get_type_fn && gobject_new_fn) {
        g_webkit_view = gobject_new_fn(webkit_web_view_get_type_fn(),
                "backend", g_webkit_view_backend,
                "web-context", g_webkit_context,
                NULL);
    } else {
        /* Kept as a defensive fallback for unusual API2 builds. The normal
         * API2 path above preserves the configured context. */
        g_webkit_view = webkit_web_view_new_fn(g_webkit_view_backend);
    }
    if (!g_webkit_view) {
        set_wpe_status(state, false, "WPE_HTML_FAIL WebView constructor returned NULL");
        return false;
    }
    app_log("wpe html view=%p", g_webkit_view);
    browser_setup_native_input_context();
    browser_install_document_start_policy();
    browser_apply_mobile_user_agent();
    connect_webkit_load_diagnostics(g_webkit_view);

    /* b86: local HTML is diagnostics-only again. Production uses the native
     * opaque cover, avoiding both this extra navigation and a black child
     * window while the remote document waits for first contentful paint. */
    if (g_startup_smoke_enabled) {
        webkit_web_view_load_html_fn(g_webkit_view, html, "about:blank");
        app_log("wpe startup diagnostic load_html called");
        if (wait_for_webkit_title_contains(webkit_web_view_get_title_fn,
                    g_webkit_view,
                    "BB10Browser Loading",
                    "startup-placeholder",
                    120,
                    local_title,
                    sizeof(local_title),
                    &wait_pass)) {
            app_log("GATE6_STARTUP_PLACEHOLDER_LOADED wait_pass=%u title=%s viewport=%dx%d",
                    wait_pass,
                    local_title[0] ? local_title : "(null)",
                    state->browser_view_width,
                    state->browser_view_height);
        } else {
            app_log("GATE6_STARTUP_PLACEHOLDER_PENDING wait_pass=%u title=%s viewport=%dx%d",
                    wait_pass,
                    local_title[0] ? local_title : "(null)",
                    state->browser_view_width,
                    state->browser_view_height);
        }
        browser_pump_briefly("gate6-startup-placeholder", 2);
    } else {
        app_log("GATE6_STARTUP_PLACEHOLDER_SKIPPED native-cover=1");
    }

    state->gate = PORT_GATE_WPE;
    set_wpe_status(state, true, "WPE_HTML_OK view=%p renderer_fd=%d",
            g_webkit_view, g_wpe_html_smoke.renderer_fd);
    app_log("WPE_HTML_OK view=%p context=%p renderer_fd=%d",
            g_webkit_view, g_webkit_context, g_wpe_html_smoke.renderer_fd);

    state->gate = PORT_GATE_NETWORK;
    set_wpe_status(state, true, "WPE_NETWORK_SKIPPED product startup");
    app_log("WPE_NETWORK_SKIPPED product_startup=1");
    return true;

    webkit_web_view_load_html_fn(g_webkit_view,
            "<!doctype html><meta charset='utf-8'><title>BB10 WPE RESET HTTP</title>",
            "about:blank");
    wait_for_webkit_title_contains(webkit_web_view_get_title_fn,
            g_webkit_view,
            "BB10 WPE RESET HTTP",
            "pre-http-reset",
            300,
            reset_title,
            sizeof(reset_title),
            &wait_pass);

    app_log("WPE_HTTP_START uri=http://example.com/");
    webkit_web_view_load_uri_fn(g_webkit_view, "http://example.com/");
    if (!wait_for_webkit_title_contains(webkit_web_view_get_title_fn,
                g_webkit_view,
                "Example Domain",
                "post-load-http",
                1800,
                http_title,
                sizeof(http_title),
                &wait_pass)) {
        set_wpe_status(state, false, "WPE_HTTP_FAIL title=%s",
                http_title[0] ? http_title : "(null)");
        copy_shared_debug_tail_to_path(SANDBOX_DEBUG_LOG_FILE);
        copy_shared_debug_tail_to_path(CWD_DEBUG_LOG_FILE);
        return false;
    }
    app_log("WPE_HTTP_OK wait_pass=%u title=%s", wait_pass, http_title);

    webkit_web_view_load_html_fn(g_webkit_view,
            "<!doctype html><meta charset='utf-8'><title>BB10 WPE RESET HTTPS</title>",
            "about:blank");
    wait_for_webkit_title_contains(webkit_web_view_get_title_fn,
            g_webkit_view,
            "BB10 WPE RESET HTTPS",
            "pre-https-reset",
            300,
            reset_title,
            sizeof(reset_title),
            &wait_pass);

    app_log("WPE_HTTPS_START uri=https://example.com/");
    webkit_web_view_load_uri_fn(g_webkit_view, "https://example.com/");
    if (!wait_for_webkit_title_contains(webkit_web_view_get_title_fn,
                g_webkit_view,
                "Example Domain",
                "post-load-https",
                2400,
                https_title,
                sizeof(https_title),
                &wait_pass)) {
        set_wpe_status(state, false, "WPE_HTTPS_FAIL title=%s",
                https_title[0] ? https_title : "(null)");
        copy_shared_debug_tail_to_path(SANDBOX_DEBUG_LOG_FILE);
        copy_shared_debug_tail_to_path(CWD_DEBUG_LOG_FILE);
        return false;
    }

    app_log("WPE_HTTPS_OK wait_pass=%u title=%s", wait_pass, https_title);
    set_wpe_status(state, true, "WPE_NETWORK_OK http_title=%s https_title=%s",
            http_title[0] ? http_title : "(null)",
            https_title[0] ? https_title : "(null)");
    app_log("WPE_NETWORK_OK http_title=%s https_title=%s", http_title, https_title);
    return true;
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

static void run_wpe_loader_smoke(app_state_t *state)
{
    static const char *library_candidates[] = {
        "libWPEWebKit-2.0.so.1",
        "lib/libWPEWebKit-2.0.so.1",
        "app/native/lib/libWPEWebKit-2.0.so.1"
    };
    static const char *wpe_core_candidates[] = {
        "libwpe-1.0.so.1",
        "lib/libwpe-1.0.so.1",
        "app/native/lib/libwpe-1.0.so.1"
    };
    static const char *required_symbols[] = {
        "webkit_web_context_new",
        "webkit_web_view_new",
        "webkit_web_view_backend_new",
        "webkit_web_view_get_type"
    };

    void *handle = NULL;
    void *core_handle = NULL;
    void *backend = NULL;
    void *target = NULL;
    const char *last_error = NULL;
    const char *loaded_backend = NULL;
    char error[256];
    int renderer_fd = -1;
    size_t i;
    WPELoaderInitFn wpe_loader_init_fn = NULL;
    WPELoaderGetLoadedImplementationLibraryNameFn wpe_loader_get_loaded_fn = NULL;
    WPERendererHostCreateClientFn wpe_renderer_host_create_client_fn = NULL;
    WPERendererBackendEGLCreateFn wpe_renderer_backend_egl_create_fn = NULL;
    WPERendererBackendEGLDestroyFn wpe_renderer_backend_egl_destroy_fn = NULL;
    WPERendererBackendEGLGetNativeDisplayFn wpe_renderer_backend_egl_get_native_display_fn = NULL;
    WPERendererBackendEGLTargetCreateFn wpe_renderer_backend_egl_target_create_fn = NULL;
    WPERendererBackendEGLTargetDestroyFn wpe_renderer_backend_egl_target_destroy_fn = NULL;
    WPERendererBackendEGLTargetInitializeFn wpe_renderer_backend_egl_target_initialize_fn = NULL;
    WPERendererBackendEGLTargetGetNativeWindowFn wpe_renderer_backend_egl_target_get_native_window_fn = NULL;

    app_log("GATE0_WPE_LOADER stage=smoke-start");
    flush_runtime_logs_if_due(true);
    set_wpe_status(state, false, "starting");

    for (i = 0; i < sizeof(library_candidates) / sizeof(library_candidates[0]); i++) {
        app_log("GATE0_WPE_LOADER stage=webkit-dlopen-enter candidate=%s",
                library_candidates[i]);
        flush_runtime_logs_if_due(true);
        handle = dlopen(library_candidates[i], RTLD_NOW | RTLD_GLOBAL);
        if (handle) {
            app_log("GATE0_WPE_LOADER stage=webkit-dlopen-return candidate=%s handle=%p",
                    library_candidates[i], handle);
            flush_runtime_logs_if_due(true);
            break;
        }

        last_error = dlerror();
        app_log("GATE0_WPE_LOADER stage=webkit-dlopen-failed candidate=%s error=%s",
                library_candidates[i], last_error ? last_error : "unknown");
        flush_runtime_logs_if_due(true);
    }

    if (!handle) {
        set_wpe_status(state, false, "dlopen failed: %s", last_error ? last_error : "unknown");
        return;
    }

    for (i = 0; i < sizeof(required_symbols) / sizeof(required_symbols[0]); i++) {
        void *symbol = NULL;

        if (!resolve_jsc_symbol(handle, required_symbols[i], &symbol, error, sizeof(error))) {
            set_wpe_status(state, false, "%s", error);
            dlclose(handle);
            return;
        }

        app_log("wpe symbol ok %s=%p", required_symbols[i], symbol);
    }
    app_log("GATE0_WPE_LOADER stage=webkit-symbols-ready count=%u",
            (unsigned)(sizeof(required_symbols) / sizeof(required_symbols[0])));
    flush_runtime_logs_if_due(true);

    for (i = 0; i < sizeof(wpe_core_candidates) / sizeof(wpe_core_candidates[0]); i++) {
        app_log("GATE0_WPE_LOADER stage=libwpe-dlopen-enter candidate=%s",
                wpe_core_candidates[i]);
        flush_runtime_logs_if_due(true);
        core_handle = dlopen(wpe_core_candidates[i], RTLD_NOW | RTLD_GLOBAL);
        if (core_handle) {
            app_log("GATE0_WPE_LOADER stage=libwpe-dlopen-return candidate=%s handle=%p",
                    wpe_core_candidates[i], core_handle);
            flush_runtime_logs_if_due(true);
            break;
        }

        last_error = dlerror();
        app_log("libwpe dlopen failed candidate=%s error=%s",
                wpe_core_candidates[i], last_error ? last_error : "unknown");
        flush_runtime_logs_if_due(true);
    }

    if (!core_handle) {
        set_wpe_status(state, false, "libwpe dlopen failed: %s", last_error ? last_error : "unknown");
        dlclose(handle);
        return;
    }

#define LOAD_WPE_SYMBOL(field, fn_type, exported_name) \
    do { \
        void *symbol = NULL; \
        if (!resolve_jsc_symbol(core_handle, exported_name, &symbol, error, sizeof(error))) { \
            set_wpe_status(state, false, "%s", error); \
            dlclose(core_handle); \
            dlclose(handle); \
            return; \
        } \
        field = (fn_type)symbol; \
        app_log("libwpe symbol ok %s=%p", exported_name, symbol); \
    } while (0)

    LOAD_WPE_SYMBOL(wpe_loader_init_fn, WPELoaderInitFn, "wpe_loader_init");
    LOAD_WPE_SYMBOL(wpe_loader_get_loaded_fn, WPELoaderGetLoadedImplementationLibraryNameFn,
            "wpe_loader_get_loaded_implementation_library_name");
    LOAD_WPE_SYMBOL(wpe_renderer_host_create_client_fn, WPERendererHostCreateClientFn,
            "wpe_renderer_host_create_client");
    LOAD_WPE_SYMBOL(wpe_renderer_backend_egl_create_fn, WPERendererBackendEGLCreateFn,
            "wpe_renderer_backend_egl_create");
    LOAD_WPE_SYMBOL(wpe_renderer_backend_egl_destroy_fn, WPERendererBackendEGLDestroyFn,
            "wpe_renderer_backend_egl_destroy");
    LOAD_WPE_SYMBOL(wpe_renderer_backend_egl_get_native_display_fn, WPERendererBackendEGLGetNativeDisplayFn,
            "wpe_renderer_backend_egl_get_native_display");
    LOAD_WPE_SYMBOL(wpe_renderer_backend_egl_target_create_fn, WPERendererBackendEGLTargetCreateFn,
            "wpe_renderer_backend_egl_target_create");
    LOAD_WPE_SYMBOL(wpe_renderer_backend_egl_target_destroy_fn, WPERendererBackendEGLTargetDestroyFn,
            "wpe_renderer_backend_egl_target_destroy");
    LOAD_WPE_SYMBOL(wpe_renderer_backend_egl_target_initialize_fn, WPERendererBackendEGLTargetInitializeFn,
            "wpe_renderer_backend_egl_target_initialize");
    LOAD_WPE_SYMBOL(wpe_renderer_backend_egl_target_get_native_window_fn, WPERendererBackendEGLTargetGetNativeWindowFn,
            "wpe_renderer_backend_egl_target_get_native_window");

#undef LOAD_WPE_SYMBOL

    app_log("GATE0_WPE_LOADER stage=libwpe-symbols-ready");
    flush_runtime_logs_if_due(true);
    app_log("GATE0_WPE_LOADER stage=backend-loader-enter library=libWPEBackend-bb10.so");
    flush_runtime_logs_if_due(true);
    if (!wpe_loader_init_fn("libWPEBackend-bb10.so")) {
        set_wpe_status(state, false, "wpe_loader_init(libWPEBackend-bb10.so) failed");
        dlclose(core_handle);
        dlclose(handle);
        return;
    }

    loaded_backend = wpe_loader_get_loaded_fn();
    app_log("GATE0_WPE_LOADER stage=backend-loader-return backend=%s",
            loaded_backend ? loaded_backend : "unknown");
    flush_runtime_logs_if_due(true);

    if (g_startup_smoke_enabled) {
        app_log("GATE0_WPE_LOADER stage=renderer-client-enter diagnostic=1");
        flush_runtime_logs_if_due(true);
        renderer_fd = wpe_renderer_host_create_client_fn();
        if (renderer_fd < 0) {
            set_wpe_status(state, false, "wpe_renderer_host_create_client failed");
            dlclose(core_handle);
            dlclose(handle);
            return;
        }
        app_log("GATE0_WPE_LOADER stage=renderer-client-return fd=%d", renderer_fd);
        flush_runtime_logs_if_due(true);

        app_log("GATE0_WPE_LOADER stage=backend-objects-enter fd=%d", renderer_fd);
        flush_runtime_logs_if_due(true);
        backend = wpe_renderer_backend_egl_create_fn(renderer_fd);
        target = wpe_renderer_backend_egl_target_create_fn(renderer_fd);
        if (!backend || !target) {
            set_wpe_status(state, false, "backend object create failed backend=%p target=%p", backend, target);
            if (target)
                wpe_renderer_backend_egl_target_destroy_fn(target);
            if (backend)
                wpe_renderer_backend_egl_destroy_fn(backend);
            close(renderer_fd);
            dlclose(core_handle);
            dlclose(handle);
            return;
        }
        app_log("GATE0_WPE_LOADER stage=backend-objects-return backend=%p target=%p",
                backend, target);
        flush_runtime_logs_if_due(true);

        app_log("GATE0_WPE_LOADER stage=target-initialize-enter");
        flush_runtime_logs_if_due(true);
        wpe_renderer_backend_egl_target_initialize_fn(target, backend,
                (uint32_t)(BROWSER_DEFAULT_VIEW_WIDTH * 100 / g_render_scale_pct),
                (uint32_t)(BROWSER_DEFAULT_VIEW_HEIGHT * 100 / g_render_scale_pct));
        app_log("wpe backend egl display=%p window=%p",
                (void *)wpe_renderer_backend_egl_get_native_display_fn(backend),
                (void *)wpe_renderer_backend_egl_target_get_native_window_fn(target));
        app_log("GATE0_WPE_LOADER stage=target-initialize-return");
        flush_runtime_logs_if_due(true);

        wpe_renderer_backend_egl_target_destroy_fn(target);
        wpe_renderer_backend_egl_destroy_fn(backend);
        close(renderer_fd);
    } else {
        app_log("GATE0_WPE_PREFLIGHT_SKIPPED production=1 reason=real-webview-validates-backend");
    }

    set_wpe_status(state, true, "WPE_LOAD_OK symbols=%u backend=%s fd=%d",
            (unsigned)(sizeof(required_symbols) / sizeof(required_symbols[0])),
            loaded_backend ? loaded_backend : "unknown", renderer_fd);
    g_wpe_library_handle = handle;
    g_wpe_core_handle = core_handle;
    app_log("wpe dlopen handle retained=%p", g_wpe_library_handle);
    app_log("libwpe dlopen handle retained=%p", g_wpe_core_handle);

    if (state->wpe_smoke_ok) {
        run_wpe_local_html_smoke(state, handle, core_handle,
                wpe_renderer_host_create_client_fn,
                wpe_renderer_backend_egl_create_fn,
                wpe_renderer_backend_egl_destroy_fn,
                wpe_renderer_backend_egl_get_native_display_fn,
                wpe_renderer_backend_egl_target_create_fn,
                wpe_renderer_backend_egl_target_destroy_fn,
                wpe_renderer_backend_egl_target_initialize_fn,
                wpe_renderer_backend_egl_target_get_native_window_fn);
    }

    app_log("wpe load smoke end ok=%d", state->wpe_smoke_ok ? 1 : 0);
}

static void query_surface_size(app_state_t *state)
{
    EGLint width = 0;
    EGLint height = 0;

    eglQuerySurface(egl_disp, egl_surf, EGL_WIDTH, &width);
    eglQuerySurface(egl_disp, egl_surf, EGL_HEIGHT, &height);

    if (state->screen_width != width || state->screen_height != height) {
        app_log("GATE9_NATIVE_SURFACE_SIZE old=%dx%d new=%dx%d",
                state->screen_width, state->screen_height, width, height);
        state->screen_width = width;
        state->screen_height = height;
        g_native_overlay_dirty = true;
    }
}

static void configure_native_overlay_window(void)
{
    screen_window_t window = bbutil_screen_window();
    int zorder = 1;
    int visible = 1;
    int sensitivity = SCREEN_SENSITIVITY_ALWAYS;

    if (!window) {
        app_log("GATE6_NATIVE_OVERLAY no bbutil window");
        return;
    }

    if (screen_set_window_property_iv(window, SCREEN_PROPERTY_ZORDER, &zorder) != 0) {
        app_log("GATE6_NATIVE_OVERLAY_ZORDER_FAIL errno=%d %s", errno, strerror(errno));
    } else {
        app_log("GATE6_NATIVE_OVERLAY_ZORDER zorder=%d", zorder);
    }

    /* b40: touches over the web content must land on this window once they
     * pass through the webview child window. The default pixel-alpha hit
     * test can drop them; ALWAYS removes that variable. */
    if (screen_set_window_property_iv(window, SCREEN_PROPERTY_SENSITIVITY, &sensitivity) != 0) {
        app_log("GATE9_APP_WINDOW_SENSITIVITY_FAIL errno=%d %s", errno, strerror(errno));
    } else {
        app_log("GATE9_APP_WINDOW_SENSITIVITY sensitivity=%d", sensitivity);
    }

    if (screen_set_window_property_iv(window, SCREEN_PROPERTY_VISIBLE, &visible) != 0) {
        app_log("GATE6_NATIVE_OVERLAY_VISIBLE_FAIL errno=%d %s", errno, strerror(errno));
    } else {
        app_log("GATE6_NATIVE_OVERLAY_VISIBLE visible=%d", visible);
    }
    g_native_overlay_dirty = true;
    g_native_surface_check_pending = true;
}

static void draw_line(const char *text, int x, int y, float r, float g, float b)
{
    if (g_font) {
        bbutil_render_text(g_font, text, (float)x, (float)y, r, g, b, 1.0f);
    }
}

static void draw_indicator_text(font_t *font, const char *text, int x, int y,
        float r, float g, float b)
{
    if (font)
        bbutil_render_text_centered(font, text, (float)x, (float)y,
                24.0f, 24.0f, r, g, b, 1.0f);
}

static void draw_solid_rect(int x, int y, int width, int height,
        float r, float g, float b, float a)
{
    if (width <= 0 || height <= 0) {
        return;
    }
    glEnable(GL_SCISSOR_TEST);
    glScissor(x, y, width, height);
    glClearColor(r, g, b, a);
    glClear(GL_COLOR_BUFFER_BIT);
    glDisable(GL_SCISSOR_TEST);
}

/* Match Term49's one-font-cell IME badge. The second tiny atlas uses the BB10
 * system Malgun font and maps U+D55C to byte 0x7f, so both A and 한 have the
 * same baseline and the cyan box no longer changes apparent size by mode. */
static void draw_hangul_input_indicator(const app_state_t *state)
{
    int x;
    int y;
    const float ink = 0.03f;

    if (!state || !g_hangul_input_feature_enabled || state->screen_width < 45 ||
            state->screen_height < 40) {
        return;
    }
    x = state->screen_width - 30;
    y = state->screen_height - 30;
    draw_solid_rect(x, y, 24, 24, 0.31f, 0.75f, 0.86f, 1.0f);

    if (!hangul_enabled()) {
        /* The BB10 malgun.ttf is a Hangul-only linked-font component and has
         * no U+0041. Render Latin status text with the normal Arial atlas. */
        draw_indicator_text(g_font, "A", x, y, ink, ink, ink);
        return;
    }
    draw_indicator_text(g_indicator_font, "\x7f", x, y, ink, ink, ink);
}

static void draw_keyboard_modifier_indicators(const app_state_t *state)
{
    int y;
    int x;
    const float ink = 0.03f;

    if (!state || state->screen_width < 90 || state->screen_height < 65) {
        return;
    }
    y = state->screen_height - 58;
    x = state->screen_width - 30;

    if (g_keyboard_shift_active) {
        draw_solid_rect(x, y, 24, 24, 0.12f, 0.84f, 0.31f, 1.0f);
        /* A symmetric pixel arrow. The old three bars looked like a crooked
         * T on the bottom-left OpenGL coordinate system. */
        draw_solid_rect(x + 10, y + 4, 4, 10, ink, ink, ink, 1.0f);
        draw_solid_rect(x + 5, y + 13, 14, 3, ink, ink, ink, 1.0f);
        draw_solid_rect(x + 7, y + 16, 10, 3, ink, ink, ink, 1.0f);
        draw_solid_rect(x + 9, y + 19, 6, 3, ink, ink, ink, 1.0f);
        x -= 28;
    }
    if (g_keyboard_alt_active) {
        draw_solid_rect(x, y, 24, 24, 0.12f, 0.84f, 0.31f, 1.0f);
        draw_indicator_text(g_font, "a", x, y, ink, ink, ink);
    }
}

static void draw_browser_toolbar(const app_state_t *state)
{
    char line[256];
    int toolbar_y;

    if (!state || !state->browser_ready) {
        return;
    }
    toolbar_y = state->screen_height - BROWSER_TOOLBAR_HEIGHT;
    if (toolbar_y < 0) toolbar_y = 0;

    draw_solid_rect(0, toolbar_y, state->screen_width, BROWSER_TOOLBAR_HEIGHT,
            0.03f, 0.04f, 0.05f, 1.0f);

    if (state->browser_load_in_progress) {
        snprintf(line, sizeof(line), "%s %s  Loading %d%%",
                state->url_editing ? "EDIT" : ("BB10 " APP_VERSION),
                browser_mode_name(state->browser_mode),
                state->browser_load_progress_pct);
    } else {
        snprintf(line, sizeof(line), "%s %s  Ready",
                state->url_editing ? "EDIT" : ("BB10 " APP_VERSION),
                browser_mode_name(state->browser_mode));
    }
    draw_line(line, 12, state->screen_height - 26, 0.62f, 0.92f, 1.0f);

    snprintf(line, sizeof(line), "[B] [F] [R] %s%s",
            state->url_editing ? ">" : "",
            state->browser_url[0] ? state->browser_url : BROWSER_DEFAULT_URL);
    draw_line(line, 12, state->screen_height - 62, 0.94f, 0.98f, 1.0f);

    if (state->browser_load_in_progress && state->browser_load_progress_pct > 0) {
        int width = state->screen_width * state->browser_load_progress_pct / 100;
        draw_solid_rect(0, toolbar_y, width, 3, 0.08f, 0.64f, 0.94f, 1.0f);
    }
    draw_hangul_input_indicator(state);
    draw_keyboard_modifier_indicators(state);
}

static void render_status(const app_state_t *state)
{
    char line[256];

    glViewport(0, 0, state->screen_width, state->screen_height);

    if (g_loading_cover_visible) {
        glDisable(GL_SCISSOR_TEST);
        glClearColor(0.933f, 0.949f, 0.969f, 1.0f);
        glClear(GL_COLOR_BUFFER_BIT);
        draw_line("BB10Browser", 38, state->screen_height - 118,
                0.08f, 0.12f, 0.17f);
        draw_line(state->browser_engine_parked ? "Web engine stopped - press R or tap reload" :
                (state->browser_ready ? "Loading page..." : "Starting browser..."),
                38, state->screen_height - 170, 0.24f, 0.31f, 0.39f);
        draw_line(state->browser_status[0] ? state->browser_status : "Please wait",
                38, state->screen_height - 215, 0.38f, 0.45f, 0.53f);
        if (state->browser_ready) {
            draw_browser_toolbar(state);
        } else {
            draw_hangul_input_indicator(state);
        }
        bbutil_swap();
        return;
    }

    if (state->browser_ready) {
        glDisable(GL_SCISSOR_TEST);
        glClearColor(0.0f, 0.0f, 0.0f, 0.0f);
        glClear(GL_COLOR_BUFFER_BIT);
        draw_browser_toolbar(state);

        bbutil_swap();
        return;
    }

    glClearColor(0.055f, 0.07f, 0.09f, state->browser_ready ? 0.72f : 1.0f);
    glClear(GL_COLOR_BUFFER_BIT);

    draw_line(APP_NAME " " APP_VERSION, 28, state->screen_height - 52, 0.55f, 0.9f, 1.0f);
    draw_line("Core Native + WPE WebKit", 28, state->screen_height - 92, 0.92f, 0.94f, 0.96f);

    snprintf(line, sizeof(line), "Gate: %s%s", gate_name(state->gate),
            state->jsc_smoke_ok ? " passed" : "");
    draw_line(line, 28, state->screen_height - 140, 0.75f, 1.0f, 0.68f);

    snprintf(line, sizeof(line), "JSC: %s", state->jsc_status[0] ? state->jsc_status : "not run");
    draw_line(line, 28, state->screen_height - 190,
            state->jsc_smoke_ok ? 0.6f : 1.0f,
            state->jsc_smoke_ok ? 1.0f : 0.55f,
            state->jsc_smoke_ok ? 0.72f : 0.45f);

    snprintf(line, sizeof(line), "WPE: %s", state->wpe_status[0] ? state->wpe_status : "not run");
    draw_line(line, 28, state->screen_height - 230,
            state->wpe_smoke_ok ? 0.6f : 1.0f,
            state->wpe_smoke_ok ? 1.0f : 0.55f,
            state->wpe_smoke_ok ? 0.72f : 0.45f);

    snprintf(line, sizeof(line), "Surface: %dx%d", state->screen_width, state->screen_height);
    draw_line(line, 28, state->screen_height - 270, 0.86f, 0.89f, 0.92f);

    snprintf(line, sizeof(line), "Touch: %d down / %d move / %d up, raw=%d,%d gl-y=%d",
            state->touches, state->moves, state->releases,
            state->last_x, state->last_y, state->last_gl_y);
    draw_line(line, 28, state->screen_height - 310, 0.86f, 0.89f, 0.92f);

    snprintf(line, sizeof(line), "Last: %s id=%d type=%d pressure=%d, keys=%d, frame=%lu",
            state->last_event[0] ? state->last_event : "none",
            state->last_touch_id, state->last_touch_type, state->last_pressure,
            state->keys, state->frames);
    draw_line(line, 28, state->screen_height - 350, 0.86f, 0.89f, 0.92f);

    bbutil_swap();
}

/* b80: the WPE page is a separate child Screen window. Re-swapping this
 * native toolbar on every main-loop pass only hammers the system Screen
 * server; present it solely when the visible overlay state changes. */
static bool present_native_overlay(app_state_t *state, bool force)
{
    if (!force && !g_native_overlay_dirty) {
        g_native_overlay_skip_count++;
        return false;
    }

    render_status(state);
    state->frames++;
    g_native_overlay_dirty = false;
    g_native_overlay_swap_count++;
    return true;
}

static void log_native_overlay_stats_if_due(void)
{
    long long now = now_ms();

    if (g_native_overlay_last_stats_ms > 0 &&
            now - g_native_overlay_last_stats_ms < 10000) {
        return;
    }
    g_native_overlay_last_stats_ms = now;
    app_log("GATE9_NATIVE_OVERLAY loops=%llu swaps=%llu skipped=%llu dirty=%d",
            g_native_loop_count, g_native_overlay_swap_count,
            g_native_overlay_skip_count, g_native_overlay_dirty ? 1 : 0);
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

static bool is_enter_key(int sym, int cap)
{
    return sym == '\r' || sym == '\n' || cap == '\r' || cap == '\n' ||
        sym == KEYCODE_RETURN || cap == KEYCODE_RETURN ||
        sym == BB10_QNX_KEYCODE_RETURN || cap == BB10_QNX_KEYCODE_RETURN;
}

static bool is_backspace_key(int sym, int cap)
{
    return sym == 8 || sym == 127 || cap == 8 || cap == 127 ||
        sym == KEYCODE_BACKSPACE || cap == KEYCODE_BACKSPACE ||
        sym == BB10_QNX_KEYCODE_BACKSPACE || cap == BB10_QNX_KEYCODE_BACKSPACE;
}

static bool is_escape_key(int sym, int cap)
{
    return sym == 27 || cap == 27 ||
        sym == KEYCODE_ESCAPE || cap == KEYCODE_ESCAPE ||
        sym == KEYCODE_MENU_ESCAPE || cap == KEYCODE_MENU_ESCAPE;
}

/* SCREEN_PROPERTY_KEY_SYM carries the actual shifted/alternate character,
 * while KEY_CAP is the physical key label. DOM fallback must prefer SYM so
 * Alt+V becomes '?' instead of the cap label 'v'. */
static char printable_dom_key_char(int sym, int cap, int alternate_sym)
{
    if (sym >= 32 && sym <= 126) {
        return (char)sym;
    }
    if (alternate_sym >= 32 && alternate_sym <= 126) {
        return (char)alternate_sym;
    }
    if (cap >= 32 && cap <= 126) {
        return (char)cap;
    }
    return '\0';
}

/* Term49's proven QWERTY alternate-symbol map. QNX only puts the alternate
 * character in KEY_SYM while Alt is physically held, so a one-shot Alt latch
 * must perform the same cap-to-symbol lookup after Alt has been released. */
static char browser_sticky_alt_char(int cap)
{
    static const char caps[] = "qwertyuiopasdfghjklzxcvbnm0";
    static const char symbols[] = "#123()_-+@*456/:;'\"789?!,.0";
    const char *match = strchr(caps, tolower((unsigned char)cap));

    return match ? symbols[match - caps] : '\0';
}

static bool is_shift_key(int sym, int cap)
{
    return sym == KEYCODE_LEFT_SHIFT || sym == KEYCODE_RIGHT_SHIFT ||
        cap == KEYCODE_LEFT_SHIFT || cap == KEYCODE_RIGHT_SHIFT;
}

static bool is_space_key(int sym, int cap)
{
    return sym == KEYCODE_SPACE || cap == KEYCODE_SPACE || sym == ' ' || cap == ' ';
}

static bool is_alt_key(int sym, int cap)
{
    return sym == KEYCODE_BB_ALT_KEY || cap == KEYCODE_BB_ALT_KEY ||
        sym == KEYCODE_LEFT_ALT || sym == KEYCODE_RIGHT_ALT ||
        cap == KEYCODE_LEFT_ALT || cap == KEYCODE_RIGHT_ALT;
}

static void browser_log_modifier_state(const char *reason)
{
    g_native_overlay_dirty = true;
    app_log("GATE9_KEY_MODIFIERS shift=%d alt=%d mode=one-shot reason=%s",
            g_keyboard_shift_active ? 1 : 0,
            g_keyboard_alt_active ? 1 : 0,
            reason ? reason : "unknown");
}

static bool browser_handle_sticky_modifier(int flags, int sym, int cap)
{
    bool is_shift = is_shift_key(sym, cap);
    bool is_alt = is_alt_key(sym, cap);

    if (!is_shift && !is_alt)
        return false;
    if ((flags & SCREEN_FLAG_KEY_DOWN) == 0)
        return true;
    if ((flags & SCREEN_FLAG_KEY_REPEAT) != 0)
        return true;

    if (is_shift) {
        bool next = !g_keyboard_shift_active;
        g_keyboard_shift_active = next;
        if (next)
            g_keyboard_alt_active = false;
        browser_log_modifier_state(next ? "shift-latched" : "shift-canceled");
    } else {
        bool next = !g_keyboard_alt_active;
        g_keyboard_alt_active = next;
        if (next)
            g_keyboard_shift_active = false;
        browser_log_modifier_state(next ? "alt-latched" : "alt-canceled");
    }
    return true;
}

static void browser_consume_sticky_modifiers(int sym, int cap)
{
    if (!g_keyboard_shift_active && !g_keyboard_alt_active)
        return;
    g_keyboard_shift_active = false;
    g_keyboard_alt_active = false;
    g_native_overlay_dirty = true;
    app_log("GATE9_KEY_MODIFIERS shift=0 alt=0 mode=one-shot reason=consumed sym=%d cap=%d",
            sym, cap);
}

static bb10_native_input_context_data_t *browser_native_input_context_data(void *context)
{
    if (!context || !g_native_input_context_data_quark) {
        return NULL;
    }
    return (bb10_native_input_context_data_t *)g_object_get_qdata(
            G_OBJECT(context), g_native_input_context_data_quark);
}

static void browser_native_input_context_data_free(gpointer pointer)
{
    g_free(pointer);
}

static void browser_native_input_context_instance_init(GTypeInstance *instance,
        gpointer class_data)
{
    bb10_native_input_context_data_t *data;
    (void)class_data;
    data = g_new0(bb10_native_input_context_data_t, 1);
    data->preedit_enabled = true;
    g_object_set_qdata_full(G_OBJECT(instance), g_native_input_context_data_quark,
            data, browser_native_input_context_data_free);
}

static void browser_native_input_context_set_enable_preedit(void *context,
        gboolean enabled)
{
    bb10_native_input_context_data_t *data =
        browser_native_input_context_data(context);
    if (data) {
        data->preedit_enabled = enabled != FALSE;
    }
}

static void browser_native_input_context_get_preedit(void *context, gchar **text,
        GList **underlines, guint *cursor_offset)
{
    bb10_native_input_context_data_t *data =
        browser_native_input_context_data(context);
    const char *preedit = data && data->preedit_enabled ? data->preedit_utf8 : "";
    guint chars = (guint)g_utf8_strlen(preedit, -1);

    if (text) {
        *text = g_strdup(preedit);
    }
    if (underlines) {
        *underlines = NULL;
        if (chars > 0 && g_webkit_input_method_underline_new_fn) {
            *underlines = g_list_append(NULL,
                    g_webkit_input_method_underline_new_fn(0, chars));
        }
    }
    if (cursor_offset) {
        *cursor_offset = chars;
    }
}

static gboolean browser_native_input_context_filter_key_event(void *context,
        void *key_event)
{
    (void)context;
    (void)key_event;
    return FALSE;
}

static void browser_native_input_context_focus_in(void *context)
{
    long long now = now_ms();
    (void)context;
    g_native_input_context_focused = true;
    g_state.browser_editor_active = true;
    g_state.browser_editor_last_activity_ms = now;
    g_state.browser_governor_interaction_grace_until_ms =
        now + BROWSER_GOV_INTERACTION_GRACE_MS;
    app_log("GATE9_NATIVE_IME_FOCUS active=1");
}

static void browser_native_input_context_focus_out(void *context)
{
    (void)context;
    g_native_input_context_focused = false;
    g_state.browser_editor_active = false;
    g_state.browser_editor_rich = false;
    app_log("GATE9_NATIVE_IME_FOCUS active=0");
}

static void browser_native_input_context_reset(void *context)
{
    bb10_native_input_context_data_t *data =
        browser_native_input_context_data(context);
    if (data) {
        data->preedit_utf8[0] = '\0';
        data->preedit_started = false;
    }
    app_log("GATE9_NATIVE_IME_RESET");
}

static void browser_native_input_context_class_init(gpointer g_class,
        gpointer class_data)
{
    webkit_input_method_context_class_compat_t *klass =
        (webkit_input_method_context_class_compat_t *)g_class;
    (void)class_data;
    klass->set_enable_preedit = browser_native_input_context_set_enable_preedit;
    klass->get_preedit = browser_native_input_context_get_preedit;
    klass->filter_key_event = browser_native_input_context_filter_key_event;
    klass->notify_focus_in = browser_native_input_context_focus_in;
    klass->notify_focus_out = browser_native_input_context_focus_out;
    klass->reset = browser_native_input_context_reset;
}

static void browser_setup_native_input_context(void)
{
    static GType bb10_input_context_type;
    GType parent_type;
    GTypeQuery query;

    if (!g_webkit_view || !g_webkit_input_method_context_get_type_fn ||
            !g_webkit_web_view_set_input_method_context_fn) {
        app_log("GATE9_NATIVE_IME_SETUP available=0 fallback=all-frame-dom");
        return;
    }
    parent_type = g_webkit_input_method_context_get_type_fn();
    memset(&query, 0, sizeof(query));
    g_type_query(parent_type, &query);
    if (query.class_size < sizeof(webkit_input_method_context_class_compat_t) ||
            query.instance_size < sizeof(GTypeInstance)) {
        app_log("GATE9_NATIVE_IME_SETUP available=0 reason=abi-size class=%u expected=%u instance=%u",
                (unsigned int)query.class_size,
                (unsigned int)sizeof(webkit_input_method_context_class_compat_t),
                (unsigned int)query.instance_size);
        return;
    }
    if (!g_native_input_context_data_quark) {
        g_native_input_context_data_quark =
            g_quark_from_static_string("bb10-browser-native-input-context-data");
    }
    if (!bb10_input_context_type) {
        bb10_input_context_type = g_type_register_static_simple(parent_type,
                "BB10BrowserInputMethodContext",
                query.class_size,
                browser_native_input_context_class_init,
                query.instance_size,
                browser_native_input_context_instance_init,
                0);
    }
    if (!bb10_input_context_type) {
        app_log("GATE9_NATIVE_IME_SETUP available=0 reason=type-register");
        return;
    }
    g_native_input_context = g_object_new(bb10_input_context_type, NULL);
    if (!g_native_input_context) {
        app_log("GATE9_NATIVE_IME_SETUP available=0 reason=object-new");
        return;
    }
    g_webkit_web_view_set_input_method_context_fn(g_webkit_view,
            g_native_input_context);
    app_log("GATE9_NATIVE_IME_SETUP available=1 context=%p preedit=1 underline=%d fallback=all-frame-dom",
            g_native_input_context,
            g_webkit_input_method_underline_new_fn ? 1 : 0);
}

static int browser_encode_utf8(const hangul_char_t *characters, int count,
        char *output, size_t output_size)
{
    size_t offset = 0;
    int i;

    if (!output || output_size == 0) {
        return 0;
    }
    output[0] = '\0';
    for (i = 0; characters && i < count; ++i) {
        unsigned int ch = characters[i];
        if (ch < 0x80 && offset + 1 < output_size) {
            output[offset++] = (char)ch;
        } else if (ch < 0x800 && offset + 2 < output_size) {
            output[offset++] = (char)(0xc0 | (ch >> 6));
            output[offset++] = (char)(0x80 | (ch & 0x3f));
        } else if (offset + 3 < output_size) {
            output[offset++] = (char)(0xe0 | (ch >> 12));
            output[offset++] = (char)(0x80 | ((ch >> 6) & 0x3f));
            output[offset++] = (char)(0x80 | (ch & 0x3f));
        } else {
            break;
        }
    }
    output[offset] = '\0';
    return (int)offset;
}

static void browser_native_preedit(const hangul_char_t *characters, int count,
        const char *reason)
{
    bb10_native_input_context_data_t *data =
        browser_native_input_context_data(g_native_input_context);
    char utf8[16];
    bool had_preedit;

    if (!data || !g_native_input_context) {
        return;
    }
    had_preedit = data->preedit_utf8[0] != '\0';
    browser_encode_utf8(characters, count, utf8, sizeof(utf8));
    snprintf(data->preedit_utf8, sizeof(data->preedit_utf8), "%s", utf8);
    if (!had_preedit && data->preedit_utf8[0]) {
        data->preedit_started = true;
        g_signal_emit_by_name(g_native_input_context, "preedit-started");
    }
    g_signal_emit_by_name(g_native_input_context, "preedit-changed");
    if (had_preedit && !data->preedit_utf8[0]) {
        data->preedit_started = false;
        g_signal_emit_by_name(g_native_input_context, "preedit-finished");
    }
    app_log("GATE9_NATIVE_IME_PREEDIT chars=%d first=U+%04X focused=%d reason=%s",
            count, count > 0 ? (unsigned int)characters[0] : 0,
            g_native_input_context_focused ? 1 : 0,
            reason ? reason : "compose");
}

static void browser_native_commit(const hangul_char_t *characters, int count,
        const char *reason)
{
    bb10_native_input_context_data_t *data =
        browser_native_input_context_data(g_native_input_context);
    char utf8[32];
    bool had_preedit;

    if (!data || !g_native_input_context ||
            browser_encode_utf8(characters, count, utf8, sizeof(utf8)) <= 0) {
        return;
    }
    had_preedit = data->preedit_utf8[0] != '\0';
    g_signal_emit_by_name(g_native_input_context, "committed", utf8);
    if (had_preedit) {
        data->preedit_utf8[0] = '\0';
        g_signal_emit_by_name(g_native_input_context, "preedit-changed");
        data->preedit_started = false;
        g_signal_emit_by_name(g_native_input_context, "preedit-finished");
    }
    app_log("GATE9_NATIVE_IME_COMMIT chars=%d first=U+%04X focused=%d reason=%s",
            count, (unsigned int)characters[0],
            g_native_input_context_focused ? 1 : 0,
            reason ? reason : "compose");
}

static void browser_input_bridge_send(const char *operation,
        const hangul_char_t *characters, int count, const char *reason)
{
    char escaped[128];
    char script[420];
    size_t offset = 0;
    unsigned int id;
    int i;

    if (!operation || !g_webkit_view || !g_webkit_web_view_run_javascript_fn) {
        app_log("GATE9_INPUT_BRIDGE_SEND ok=0 op=%s reason=unavailable",
                operation ? operation : "none");
        return;
    }
    escaped[0] = '\0';
    for (i = 0; characters && i < count && offset + 7 < sizeof(escaped); ++i) {
        int written = snprintf(escaped + offset, sizeof(escaped) - offset,
                "\\u%04x", (unsigned int)characters[i]);
        if (written <= 0 || (size_t)written >= sizeof(escaped) - offset) {
            break;
        }
        offset += (size_t)written;
    }
    id = ++g_input_bridge_sequence;
    if (!id) {
        id = ++g_input_bridge_sequence;
    }
    snprintf(script, sizeof(script),
            "window.postMessage({marker:'__bb10InputBridgeCommand',id:%u,op:'%s',text:'%s'},'*')",
            id, operation, escaped);
    g_webkit_web_view_run_javascript_fn(g_webkit_view, script, NULL, NULL, NULL);
    app_log("GATE9_INPUT_BRIDGE_SEND id=%u op=%s chars=%d first=U+%04X reason=%s",
            id, operation, count,
            count > 0 && characters ? (unsigned int)characters[0] : 0,
            reason ? reason : "unknown");
}

static void browser_deliver_composed_text(const char *operation,
        const hangul_char_t *characters, int count, const char *reason)
{
    if (g_native_input_context && g_native_input_context_focused) {
        if (strcmp(operation, "preedit") == 0) {
            browser_native_preedit(characters, count, reason);
        } else {
            browser_native_commit(characters, count, reason);
        }
        return;
    }
    browser_input_bridge_send(operation, characters, count, reason);
}

static void browser_insert_hangul_text(const hangul_char_t *characters, int count,
        const char *reason)
{
    browser_deliver_composed_text("commit", characters, count, reason);
}

static void browser_flush_hangul(const char *reason)
{
    hangul_char_t output[4];
    int count;

    if (!hangul_enabled()) {
        return;
    }
    count = hangul_flush(output, (int)(sizeof(output) / sizeof(output[0])));
    if (count > 0) {
        browser_insert_hangul_text(output, count, reason);
    }
}

static void browser_update_hangul_preedit(const char *reason)
{
    hangul_char_t preview[2];
    int count = hangul_get_preedit(preview,
            (int)(sizeof(preview) / sizeof(preview[0])));
    browser_deliver_composed_text("preedit", preview, count, reason);
}

static bool browser_dispatch_web_key(uint32_t key_code,
        uint32_t hardware_key_code)
{
    struct wpe_input_keyboard_event event;

    if (!g_wpe_view_backend ||
            !g_wpe_view_backend_dispatch_keyboard_event_fn) {
        return false;
    }
    memset(&event, 0, sizeof(event));
    event.time = (uint32_t)(now_ms() & 0xffffffffu);
    event.key_code = key_code;
    event.hardware_key_code = hardware_key_code;
    event.pressed = true;
    g_wpe_view_backend_dispatch_keyboard_event_fn(g_wpe_view_backend, &event);
    event.pressed = false;
    g_wpe_view_backend_dispatch_keyboard_event_fn(g_wpe_view_backend, &event);
    return true;
}

static void browser_delete_backward(int sym, int cap)
{
    /* QNX reports Backspace as 0xF008, while libwpe expects the XKB keysym
     * 0xFF08. b107 forwarded the QNX value unchanged and b108/b109 then tried
     * a DOM fallback which cannot own Naver Cafe's cross-origin editor model.
     * Send one normalized native key so WebKit performs the edit in the
     * actually focused frame. Active Hangul preedit is consumed earlier. */
    if (browser_dispatch_web_key(WPE_KEYSYM_BACKSPACE, 0)) {
        app_log("GATE9_BACKSPACE_SINGLE method=wpe-keysym key=0x%X raw_sym=%d raw_cap=%d rich=%d native_ime=%d",
                WPE_KEYSYM_BACKSPACE, sym, cap,
                g_state.browser_editor_rich ? 1 : 0,
                g_native_input_context_focused ? 1 : 0);
        return;
    }
    browser_input_bridge_send("delete", NULL, 0, "backspace-no-wpe-backend");
    app_log("GATE9_BACKSPACE_SINGLE method=all-frame-dom-fallback raw_sym=%d raw_cap=%d",
            sym, cap);
}

static void browser_handle_keyboard(app_state_t *state, int flags, int sym, int cap,
        int alternate_sym, int modifiers)
{
    char ch;
    char dom_ch;
    char sticky_alt_ch = '\0';
    size_t length;
    bool sticky_shift;
    bool sticky_alt;
    int effective_sym = sym;
    int effective_modifiers = modifiers;

    if (browser_handle_sticky_modifier(flags, sym, cap))
        return;

    if ((flags & SCREEN_FLAG_KEY_DOWN) == 0) {
        return;
    }
    if ((flags & SCREEN_FLAG_KEY_REPEAT) != 0 && !is_backspace_key(sym, cap)) {
        return;
    }

    sticky_shift = g_keyboard_shift_active;
    sticky_alt = g_keyboard_alt_active;
    if (sticky_shift)
        effective_modifiers |= KEYMOD_SHIFT;
    if (sticky_alt) {
        effective_modifiers |= KEYMOD_ALT;
        sticky_alt_ch = browser_sticky_alt_char(cap);
        if (sticky_alt_ch)
            effective_sym = (unsigned char)sticky_alt_ch;
    } else if (sticky_shift && effective_sym >= 'a' && effective_sym <= 'z') {
        effective_sym = effective_sym - 'a' + 'A';
    }
    browser_consume_sticky_modifiers(sym, cap);

    if (!state->url_editing && !state->browser_engine_parked) {
        long long interaction_now = now_ms();
        state->browser_governor_interaction_grace_until_ms =
            interaction_now + BROWSER_GOV_INTERACTION_GRACE_MS;
        if (state->browser_editor_active || g_native_input_context_focused) {
            state->browser_editor_last_activity_ms = interaction_now;
        }
        browser_governor_resume_page(state, "keyboard");
    }

    ch = printable_dom_key_char(effective_sym, cap, alternate_sym);
    dom_ch = ch;
    app_log("keyboard event keys=%d flags=0x%x sym=%d effective_sym=%d cap=%d alt=%d mod=0x%x sticky_shift=%d sticky_alt=%d ch=%c editing=%d ime=%s",
            state->keys, flags, sym, effective_sym, cap, alternate_sym,
            effective_modifiers,
            sticky_shift ? 1 : 0, sticky_alt ? 1 : 0,
            ch ? ch : '.', state->url_editing ? 1 : 0,
            hangul_enabled() ? "han" : "A");

    /* b106: the parked-state status explicitly offered the physical R key,
     * but the generic parked check below discarded it before browser_reload()
     * could ever run. Handle the recovery key first; normal page shortcuts
     * remain disabled so typing an r into web content is unaffected. */
    if (state->browser_engine_parked && !state->url_editing &&
            (sym == 'r' || sym == 'R' || cap == 'r' || cap == 'R')) {
        app_log("GATE9_ENGINE_RESTART_KEY sym=%d cap=%d", sym, cap);
        browser_reload(state);
        return;
    }

    if (g_hangul_input_feature_enabled && is_space_key(sym, cap) &&
            (effective_modifiers & KEYMOD_SHIFT)) {
        browser_flush_hangul("ime-toggle");
        hangul_toggle();
        g_native_overlay_dirty = true;
        app_log("GATE9_HANGUL_TOGGLE mode=%s trigger=Shift+Space",
                hangul_enabled() ? "han" : "A");
        return;
    }

    if (state->url_editing) {
        if (is_enter_key(sym, cap)) {
            state->url_editing = false;
            browser_load_url(state, state->browser_url);
            return;
        }
        if (is_escape_key(sym, cap)) {
            state->url_editing = false;
            snprintf(state->browser_url, sizeof(state->browser_url), "%s",
                    state->browser_committed_url[0] ? state->browser_committed_url : BROWSER_DEFAULT_URL);
            set_browser_status(state, "URL edit canceled");
            return;
        }
        if (is_backspace_key(sym, cap)) {
            length = strlen(state->browser_url);
            if (length > 0) {
                state->browser_url[length - 1] = '\0';
            }
            set_browser_status(state, "Editing URL");
            return;
        }
        if (ch) {
            length = strlen(state->browser_url);
            if (length + 1 < sizeof(state->browser_url)) {
                state->browser_url[length] = ch;
                state->browser_url[length + 1] = '\0';
            }
            set_browser_status(state, "Editing URL");
            return;
        }
        return;
    }

    if (state->browser_engine_parked) {
        app_log("GATE9_KEY_TO_WEB_SKIP reason=engine-parked sym=%d cap=%d",
                sym, cap);
        return;
    }

    if (g_hangul_input_feature_enabled && hangul_enabled()) {
        hangul_char_t output[4];
        int consumed = 0;
        int count = hangul_process_key(sym, effective_modifiers, output,
                (int)(sizeof(output) / sizeof(output[0])), &consumed);

        if (count > 0) {
            browser_deliver_composed_text("commit", output, count, "compose");
        }
        if (consumed) {
            browser_update_hangul_preedit("compose");
            app_log("GATE9_HANGUL_KEY consumed=1 sym=%d output=%d", sym, count);
            return;
        }
    }

    if (is_backspace_key(sym, cap)) {
        browser_delete_backward(sym, cap);
        return;
    }

    if (is_enter_key(sym, cap)) {
        /* QNX's 0xF00D is not an XKB Return keysym. Normalize it so a
         * contenteditable inserts a paragraph while a normal form retains
         * its native submit behavior. */
        browser_flush_hangul("enter");
        if (browser_dispatch_web_key(WPE_KEYSYM_RETURN, 0)) {
            app_log("GATE9_ENTER_SINGLE method=wpe-keysym key=0x%X raw_sym=%d raw_cap=%d rich=%d native_ime=%d",
                    WPE_KEYSYM_RETURN, sym, cap,
                    state->browser_editor_rich ? 1 : 0,
                    g_native_input_context_focused ? 1 : 0);
        } else {
            app_log("GATE9_ENTER_SINGLE method=unavailable raw_sym=%d raw_cap=%d",
                    sym, cap);
        }
        return;
    }

    if (state->browser_editor_rich && dom_ch) {
        hangul_char_t text = (hangul_char_t)(unsigned char)dom_ch;
        browser_input_bridge_send("insert", &text, 1, "rich-editor-ascii-fallback");
        app_log("GATE9_KEY_TO_WEB method=all-frame-dom sym=%d cap=%d ch=%c",
                sym, cap, dom_ch);
        return;
    }

    /* b61: physical keys are TEXT for the focused web page, not app
     * shortcuts. The old single-letter shortcuts ('f' go-forward, 'j'
     * mode-toggle, 'b' go-back) reloaded the page mid-session and crashed
     * the driver — that was the search-box-tap phone death. Forward every
     * key to WebKit and drop the destructive shortcuts entirely. */
    if (browser_dispatch_web_key((uint32_t)effective_sym, (uint32_t)cap)) {
        app_log("GATE9_KEY_TO_WEB sym=%d effective_sym=%d cap=%d ch=%c",
                sym, effective_sym, cap, ch ? ch : '.');
    }
}

static int clamp_int(int value, int minimum, int maximum)
{
    if (value < minimum) {
        return minimum;
    }
    if (value > maximum) {
        return maximum;
    }
    return value;
}

static bool browser_screen_to_web_point(app_state_t *state, int screen_x, int screen_y, int *web_x, int *web_y)
{
    int local_x;
    int local_y;
    int source_x;
    int source_y;
    int source_width;
    int source_height;
    int mapped_x;
    int mapped_y;

    if (!state || !state->browser_ready || !g_wpe_view_backend) {
        return false;
    }

    local_x = screen_x * 100 / g_render_scale_pct;
    local_y = (screen_y - BROWSER_TOOLBAR_HEIGHT) * 100 / g_render_scale_pct;
    if (local_x < 0 || screen_y < BROWSER_TOOLBAR_HEIGHT ||
            local_x >= state->browser_view_width ||
            local_y >= state->browser_view_height) {
        return false;
    }

    source_x = state->browser_screen_source_x;
    source_y = state->browser_screen_source_y;
    source_width = state->browser_screen_source_width > 0 ?
        state->browser_screen_source_width : state->browser_view_width;
    source_height = state->browser_screen_source_height > 0 ?
        state->browser_screen_source_height : state->browser_view_height;
    mapped_x = source_x + (int)((long long)local_x * source_width /
            state->browser_view_width);
    mapped_y = source_y + (int)((long long)local_y * source_height /
            state->browser_view_height);
    mapped_x = clamp_int(mapped_x, 0, state->browser_view_width - 1);
    mapped_y = clamp_int(mapped_y, 0, state->browser_view_height - 1);

    if (web_x) {
        *web_x = mapped_x;
    }
    if (web_y) {
        *web_y = mapped_y;
    }
    return true;
}

/* Movement below this many pixels stays a tap (click); beyond it the gesture
 * becomes a scroll drag. */
#define BROWSER_TOUCH_TAP_SLOP_PX 20
#define BROWSER_TOUCH_TAP_MAX_MS 350
#define BROWSER_PINCH_ZOOM_MIN_PCT 100
#define BROWSER_PINCH_ZOOM_MAX_PCT 300
#define BROWSER_PINCH_ZOOM_APPLY_MS 33

static int browser_scroll_direction(void)
{
    static int cached; /* 0 unknown, 1 natural, -1 inverted */
    char buffer[32];
    const char *source_path = NULL;

    if (cached) {
        return cached;
    }

    /* The QNX WPE 2D axis path follows content-drag direction: +1 matches
     * the user's finger. b86 incorrectly applied desktop wheel semantics. */
    cached = 1;
    if (read_config_text(LOG_DIR "/scroll-invert.txt", "data/scroll-invert.txt",
                buffer, sizeof(buffer), &source_path) &&
            browser_text_is_true(buffer)) {
        cached = -1;
    }
    app_log("GATE9_SCROLL_DIRECTION %s", cached == 1 ? "natural" : "inverted");
    return cached;
}

/* b55: finger deltas were amplified downstream (a light flick flew to the
 * bottom of the page). Scale axis deltas by scroll-scale.txt percent,
 * default 35%. */
static int browser_scroll_scale_percent(void)
{
    static int cached; /* 0 unknown */
    char buffer[32];
    const char *source_path = NULL;

    if (cached) {
        return cached;
    }

    cached = 100; /* b57: pixel-exact deltas — 100 = finger-1:1 */
    if (read_config_text(LOG_DIR "/scroll-scale.txt", "data/scroll-scale.txt",
                buffer, sizeof(buffer), &source_path)) {
        char *end = NULL;
        long parsed = strtol(buffer, &end, 10);
        if (end != buffer && parsed >= 5 && parsed <= 400) {
            cached = (int)parsed;
        }
    }
    app_log("GATE9_SCROLL_SCALE percent=%d", cached);
    return cached;
}

static void browser_touch_highlight_clear(int delay_ms)
{
    char script[192];

    if (!g_touch_highlight_enabled || !g_webkit_view ||
            !g_webkit_web_view_run_javascript_fn) {
        return;
    }
    snprintf(script, sizeof(script),
            "window.__bb10TouchFeedback&&window.__bb10TouchFeedback.clear(%d)",
            delay_ms > 0 ? delay_ms : 0);
    g_webkit_web_view_run_javascript_fn(g_webkit_view, script, NULL, NULL, NULL);
}

static int browser_touch_slot_index(app_state_t *state, int touch_id)
{
    int i;
    int effective_id = touch_id >= 0 ? touch_id : 0;

    for (i = 0; i < 2; ++i) {
        if (state->browser_touch_slot_down[i] &&
                state->browser_touch_slot_id[i] == effective_id)
            return i;
    }
    return -1;
}

static int browser_touch_slot_count(app_state_t *state)
{
    return (state->browser_touch_slot_down[0] ? 1 : 0) +
        (state->browser_touch_slot_down[1] ? 1 : 0);
}

static int browser_touch_slot_claim(app_state_t *state, int touch_id, int x, int y)
{
    int i = browser_touch_slot_index(state, touch_id);
    int effective_id = touch_id >= 0 ? touch_id : 0;

    if (i < 0) {
        for (i = 0; i < 2; ++i) {
            if (!state->browser_touch_slot_down[i])
                break;
        }
        if (i >= 2)
            return -1;
        state->browser_touch_slot_down[i] = true;
        state->browser_touch_slot_id[i] = effective_id;
    }
    state->browser_touch_slot_x[i] = x;
    state->browser_touch_slot_y[i] = y;
    return i;
}

static void browser_touch_slot_release(app_state_t *state, int touch_id)
{
    int i = browser_touch_slot_index(state, touch_id);
    if (i >= 0)
        state->browser_touch_slot_down[i] = false;
}

static double browser_pinch_distance(app_state_t *state)
{
    double dx;
    double dy;

    if (!state->browser_touch_slot_down[0] || !state->browser_touch_slot_down[1])
        return 0.0;
    dx = (double)(state->browser_touch_slot_x[0] - state->browser_touch_slot_x[1]);
    dy = (double)(state->browser_touch_slot_y[0] - state->browser_touch_slot_y[1]);
    return sqrt(dx * dx + dy * dy);
}

static void browser_pinch_midpoint(app_state_t *state, int *screen_x, int *screen_y)
{
    if (screen_x)
        *screen_x = (state->browser_touch_slot_x[0] +
                state->browser_touch_slot_x[1]) / 2;
    if (screen_y)
        *screen_y = (state->browser_touch_slot_y[0] +
                state->browser_touch_slot_y[1]) / 2;
}

static bool browser_apply_screen_magnifier(app_state_t *state, int magnify_pct,
        int source_x, int source_y, const char *reason)
{
    int source_size[2];
    int source_position[2];
    int old_width;
    int applied = 0;
    int i;

    if (!state || state->browser_view_width <= 0 || state->browser_view_height <= 0)
        return false;

    magnify_pct = clamp_int(magnify_pct, BROWSER_PINCH_ZOOM_MIN_PCT,
            BROWSER_PINCH_ZOOM_MAX_PCT);
    source_size[0] = clamp_int((state->browser_view_width * 100 + magnify_pct / 2) /
            magnify_pct, 1, state->browser_view_width);
    source_size[1] = clamp_int((state->browser_view_height * 100 + magnify_pct / 2) /
            magnify_pct, 1, state->browser_view_height);
    source_position[0] = clamp_int(source_x, 0,
            state->browser_view_width - source_size[0]);
    source_position[1] = clamp_int(source_y, 0,
            state->browser_view_height - source_size[1]);
    old_width = state->browser_screen_source_width > 0 ?
        state->browser_screen_source_width : state->browser_view_width;

    for (i = 0; i < state->browser_web_window_count; ++i) {
        screen_window_t window = state->browser_web_windows[i];
        int first_rc;
        int second_rc;

        if (!window)
            continue;
        errno = 0;
        if (source_size[0] < old_width) {
            first_rc = screen_set_window_property_iv(window,
                    SCREEN_PROPERTY_SOURCE_SIZE, source_size);
            second_rc = first_rc == 0 ? screen_set_window_property_iv(window,
                    SCREEN_PROPERTY_SOURCE_POSITION, source_position) : -1;
        } else {
            first_rc = screen_set_window_property_iv(window,
                    SCREEN_PROPERTY_SOURCE_POSITION, source_position);
            second_rc = first_rc == 0 ? screen_set_window_property_iv(window,
                    SCREEN_PROPERTY_SOURCE_SIZE, source_size) : -1;
        }
        if (first_rc == 0 && second_rc == 0) {
            applied++;
        } else {
            int saved_errno = errno;
            app_log("GATE9_SCREEN_MAGNIFIER_WINDOW_FAIL window=%p rc=%d/%d errno=%d reason=%s",
                    (void *)window, first_rc, second_rc, saved_errno,
                    reason ? reason : "unknown");
            state->browser_web_windows[i] = NULL;
        }
    }

    if (applied <= 0)
        return false;
    if (bbutil_screen_context() && screen_flush_context(bbutil_screen_context(), 0) != 0) {
        app_log("GATE9_SCREEN_MAGNIFIER_FLUSH_FAIL errno=%d reason=%s",
                errno, reason ? reason : "unknown");
    }
    state->browser_screen_magnify_pct = magnify_pct;
    state->browser_screen_source_x = source_position[0];
    state->browser_screen_source_y = source_position[1];
    state->browser_screen_source_width = source_size[0];
    state->browser_screen_source_height = source_size[1];
    return true;
}

static void browser_reset_screen_magnifier(app_state_t *state, const char *reason)
{
    if (!state)
        return;
    if (!browser_apply_screen_magnifier(state, 100, 0, 0, reason)) {
        state->browser_screen_magnify_pct = 100;
        state->browser_screen_source_x = 0;
        state->browser_screen_source_y = 0;
        state->browser_screen_source_width = state->browser_view_width;
        state->browser_screen_source_height = state->browser_view_height;
    }
}

static void browser_register_web_window(app_state_t *state, screen_window_t window)
{
    int size[2] = { 0, 0 };
    int buffer_size[2] = { 0, 0 };
    int source_size[2] = { 0, 0 };
    int position[2] = { 0, 0 };
    int size_rc;
    int buffer_rc;
    int source_rc;
    int position_rc;
    bool matches;
    int i;

    if (!state || !window)
        return;
    size_rc = screen_get_window_property_iv(window, SCREEN_PROPERTY_SIZE, size);
    buffer_rc = screen_get_window_property_iv(window, SCREEN_PROPERTY_BUFFER_SIZE,
            buffer_size);
    source_rc = screen_get_window_property_iv(window, SCREEN_PROPERTY_SOURCE_SIZE,
            source_size);
    position_rc = screen_get_window_property_iv(window, SCREEN_PROPERTY_POSITION,
            position);
    matches = (size_rc == 0 && size[0] == state->browser_view_width &&
            size[1] == state->browser_view_height) ||
        (buffer_rc == 0 && buffer_size[0] == state->browser_view_width &&
         buffer_size[1] == state->browser_view_height);
    app_log("GATE9_FOREIGN_WINDOW_GEOMETRY window=%p match=%d pos=%d,%d size=%d,%d buffer=%d,%d source=%d,%d rc=%d/%d/%d/%d",
            (void *)window, matches ? 1 : 0,
            position[0], position[1], size[0], size[1],
            buffer_size[0], buffer_size[1], source_size[0], source_size[1],
            position_rc, size_rc, buffer_rc, source_rc);
    if (!matches)
        return;
    for (i = 0; i < state->browser_web_window_count; ++i) {
        if (state->browser_web_windows[i] == window)
            return;
    }
    if (state->browser_web_window_count >= BROWSER_WEB_WINDOW_MAX) {
        memmove(&state->browser_web_windows[0], &state->browser_web_windows[1],
                sizeof(state->browser_web_windows[0]) * (BROWSER_WEB_WINDOW_MAX - 1));
        state->browser_web_window_count = BROWSER_WEB_WINDOW_MAX - 1;
    }
    state->browser_web_windows[state->browser_web_window_count++] = window;
    if (state->browser_screen_magnify_pct <= 0) {
        state->browser_screen_magnify_pct = 100;
        state->browser_screen_source_width = state->browser_view_width;
        state->browser_screen_source_height = state->browser_view_height;
    } else if (state->browser_screen_magnify_pct > 100) {
        browser_apply_screen_magnifier(state, state->browser_screen_magnify_pct,
                state->browser_screen_source_x, state->browser_screen_source_y,
                "window-create");
    }
}

static bool browser_handle_pinch(app_state_t *state, int screen_event_type,
        int screen_x, int screen_y, int touch_id)
{
    int slot;

    if (!state || !g_pinch_zoom_enabled || !g_webkit_view ||
            state->browser_web_window_count <= 0)
        return false;

    if (screen_event_type == SCREEN_EVENT_MTOUCH_TOUCH) {
        int ignored_x;
        int ignored_y;
        if (!browser_screen_to_web_point(state, screen_x, screen_y,
                    &ignored_x, &ignored_y))
            return false;
        slot = browser_touch_slot_claim(state, touch_id, screen_x, screen_y);
        if (slot < 0)
            return state->browser_pinch_active;
        if (browser_touch_slot_count(state) == 2 && !state->browser_pinch_active) {
            double distance = browser_pinch_distance(state);
            if (distance >= 20.0) {
                int midpoint_x;
                int midpoint_y;
                int anchor_x;
                int anchor_y;
                browser_pinch_midpoint(state, &midpoint_x, &midpoint_y);
                if (!browser_screen_to_web_point(state, midpoint_x, midpoint_y,
                            &anchor_x, &anchor_y))
                    return false;
                state->browser_pinch_active = true;
                state->browser_pinch_block_until_release = true;
                state->browser_pinch_start_distance = distance;
                state->browser_pinch_start_magnify_pct =
                    state->browser_screen_magnify_pct > 0 ?
                    state->browser_screen_magnify_pct : 100;
                state->browser_pinch_anchor_buffer_x = anchor_x;
                state->browser_pinch_anchor_buffer_y = anchor_y;
                state->browser_pinch_last_apply_ms = 0;
                state->browser_touch_active = false;
                state->browser_touch_moved = true;
                browser_touch_highlight_clear(0);
                app_log("GATE9_PINCH_START mode=screen-compositor distance=%.1f page_zoom_pct=%d magnify_pct=%d anchor=%d,%d ids=%d,%d",
                        distance, g_browser_zoom_pct,
                        state->browser_pinch_start_magnify_pct, anchor_x, anchor_y,
                        state->browser_touch_slot_id[0], state->browser_touch_slot_id[1]);
                return true;
            }
        }
        return state->browser_pinch_active;
    }

    slot = browser_touch_slot_index(state, touch_id);
    if (slot >= 0) {
        state->browser_touch_slot_x[slot] = screen_x;
        state->browser_touch_slot_y[slot] = screen_y;
    }

    if (state->browser_pinch_active) {
        if (screen_event_type == SCREEN_EVENT_MTOUCH_MOVE &&
                browser_touch_slot_count(state) == 2) {
            double distance = browser_pinch_distance(state);
            long long now = now_ms();
            int magnify_pct;

            if (distance > 0.0 && state->browser_pinch_start_distance > 0.0 &&
                    (state->browser_pinch_last_apply_ms <= 0 ||
                     now - state->browser_pinch_last_apply_ms >= BROWSER_PINCH_ZOOM_APPLY_MS)) {
                int midpoint_x;
                int midpoint_y;
                int local_x;
                int local_y;
                int source_width;
                int source_height;
                int source_x;
                int source_y;
                magnify_pct = (int)((double)state->browser_pinch_start_magnify_pct *
                        distance / state->browser_pinch_start_distance + 0.5);
                magnify_pct = clamp_int(magnify_pct, BROWSER_PINCH_ZOOM_MIN_PCT,
                        BROWSER_PINCH_ZOOM_MAX_PCT);
                browser_pinch_midpoint(state, &midpoint_x, &midpoint_y);
                local_x = clamp_int(midpoint_x * 100 / g_render_scale_pct,
                        0, state->browser_view_width - 1);
                local_y = clamp_int((midpoint_y - BROWSER_TOOLBAR_HEIGHT) * 100 /
                        g_render_scale_pct, 0, state->browser_view_height - 1);
                source_width = clamp_int((state->browser_view_width * 100 +
                            magnify_pct / 2) / magnify_pct,
                        1, state->browser_view_width);
                source_height = clamp_int((state->browser_view_height * 100 +
                            magnify_pct / 2) / magnify_pct,
                        1, state->browser_view_height);
                source_x = (int)(state->browser_pinch_anchor_buffer_x -
                        (double)local_x * source_width / state->browser_view_width + 0.5);
                source_y = (int)(state->browser_pinch_anchor_buffer_y -
                        (double)local_y * source_height / state->browser_view_height + 0.5);
                browser_apply_screen_magnifier(state, magnify_pct,
                        source_x, source_y, "pinch");
                state->browser_pinch_last_apply_ms = now;
                state->browser_last_touch_ms = now;
                state->browser_governor_interaction_grace_until_ms =
                    now + BROWSER_GOV_INTERACTION_GRACE_MS;
            }
            return true;
        }
        if (screen_event_type == SCREEN_EVENT_MTOUCH_RELEASE) {
            browser_touch_slot_release(state, touch_id);
            state->browser_pinch_active = false;
            state->browser_touch_active = false;
            state->browser_touch_moved = false;
            if (browser_touch_slot_count(state) == 0)
                state->browser_pinch_block_until_release = false;
            app_log("GATE9_PINCH_END mode=screen-compositor page_zoom_pct=%d magnify_pct=%d source=%d,%d/%dx%d remaining=%d",
                    g_browser_zoom_pct, state->browser_screen_magnify_pct,
                    state->browser_screen_source_x, state->browser_screen_source_y,
                    state->browser_screen_source_width,
                    state->browser_screen_source_height,
                    browser_touch_slot_count(state));
            return true;
        }
        return true;
    }

    if (state->browser_pinch_block_until_release) {
        if (screen_event_type == SCREEN_EVENT_MTOUCH_RELEASE) {
            browser_touch_slot_release(state, touch_id);
            if (browser_touch_slot_count(state) == 0)
                state->browser_pinch_block_until_release = false;
        }
        return true;
    }

    if (screen_event_type == SCREEN_EVENT_MTOUCH_RELEASE)
        browser_touch_slot_release(state, touch_id);
    return false;
}

static void browser_dispatch_click(int web_x, int web_y, uint32_t event_time)
{
    struct wpe_input_pointer_event pointer_event;

    /* Move the pointer to the tap position first so hover/hit state matches. */
    memset(&pointer_event, 0, sizeof(pointer_event));
    pointer_event.type = WPE_INPUT_POINTER_EVENT_TYPE_MOTION;
    pointer_event.time = event_time;
    pointer_event.x = web_x;
    pointer_event.y = web_y;
    g_wpe_view_backend_dispatch_pointer_event_fn(g_wpe_view_backend, &pointer_event);

    pointer_event.type = WPE_INPUT_POINTER_EVENT_TYPE_BUTTON;
    pointer_event.button = 1;
    pointer_event.state = 1;
    pointer_event.modifiers = WPE_INPUT_POINTER_MODIFIER_BUTTON1;
    g_wpe_view_backend_dispatch_pointer_event_fn(g_wpe_view_backend, &pointer_event);

    pointer_event.state = 0;
    pointer_event.modifiers = 0;
    g_wpe_view_backend_dispatch_pointer_event_fn(g_wpe_view_backend, &pointer_event);
}

static void browser_dispatch_scroll(int web_x, int web_y, int delta_x, int delta_y,
        uint32_t event_time)
{
    struct wpe_input_axis_2d_event axis_event;
    int direction = browser_scroll_direction();
    int scale = browser_scroll_scale_percent();
    double scaled_y = (double)(delta_y * scale) / 100.0;
    double scaled_x = (double)(delta_x * scale) / 100.0;

    if (scaled_x == 0.0 && scaled_y == 0.0) {
        return;
    }

    /* b57: 2D smooth axis event — deltas are PIXELS, so the page moves
     * exactly as far as the finger did (scroll-scale.txt=100 is 1:1). */
    memset(&axis_event, 0, sizeof(axis_event));
    axis_event.base.type = (enum wpe_input_axis_event_type)
            (WPE_INPUT_AXIS_EVENT_TYPE_MASK_2D | WPE_INPUT_AXIS_EVENT_TYPE_MOTION_SMOOTH);
    axis_event.base.time = event_time;
    axis_event.base.x = web_x;
    axis_event.base.y = web_y;
    axis_event.x_axis = direction * scaled_x;
    axis_event.y_axis = direction * scaled_y;
    g_wpe_view_backend_dispatch_axis_event_fn(g_wpe_view_backend, &axis_event.base);
}

static bool browser_dispatch_content_touch(app_state_t *state, int screen_event_type,
        int screen_x, int screen_y, int touch_id)
{
    uint32_t event_time = (uint32_t)(now_ms() & 0xffffffffu);
    int web_x = 0;
    int web_y = 0;
    int effective_touch_id = touch_id >= 0 ? touch_id : 0;

    if (state && state->browser_engine_parked) {
        if (screen_event_type == SCREEN_EVENT_MTOUCH_TOUCH) {
            app_log("GATE6_TOUCH_DISPATCH_SKIP reason=engine-parked screen=%d,%d",
                    screen_x, screen_y);
        }
        return false;
    }

    if (!state || !g_wpe_view_backend ||
            !g_wpe_view_backend_dispatch_pointer_event_fn ||
            !g_wpe_view_backend_dispatch_axis_event_fn) {
        app_log("GATE6_TOUCH_DISPATCH_SKIP reason=missing-backend type=%d backend=%p",
                screen_event_type, g_wpe_view_backend);
        return false;
    }

    if (browser_handle_pinch(state, screen_event_type, screen_x, screen_y, touch_id))
        return true;

    if (screen_event_type == SCREEN_EVENT_MTOUCH_TOUCH) {
        if (!browser_screen_to_web_point(state, screen_x, screen_y, &web_x, &web_y)) {
            state->browser_touch_active = false;
            app_log("GATE6_TOUCH_DISPATCH_SKIP reason=outside-web screen=%d,%d view=%dx%d toolbar=%d",
                    screen_x, screen_y,
                    state->browser_view_width,
                    state->browser_view_height,
                    BROWSER_TOOLBAR_HEIGHT);
            return false;
        }
        if (hangul_enabled() && hangul_has_preedit()) {
            /* Commit to the old focused editor before the tap moves focus. */
            browser_flush_hangul("touch-focus-change");
        }
        /* b95/b96: b94 could resume a low-memory page on touch-down and suspend
         * it again 2ms later, before release dispatched the actual click.
         * The 400MB guard remains active; the soft pause gets a
         * 15-second sliding grace period so navigation and editor focus can
         * complete before an idle low-memory page is hidden. */
        state->browser_governor_interaction_grace_until_ms =
            now_ms() + BROWSER_GOV_INTERACTION_GRACE_MS;
        browser_governor_resume_page(state, "touch");
        state->browser_last_touch_ms = now_ms();
        state->browser_touch_active = true;
        state->browser_touch_moved = false;
        state->browser_touch_start_x = web_x;
        state->browser_touch_start_y = web_y;
        state->browser_touch_start_ms = now_ms();
        state->browser_touch_last_x = web_x;
        state->browser_touch_last_y = web_y;
        app_log("GATE9_TOUCH_DOWN web=%d,%d id=%d", web_x, web_y, effective_touch_id);
    } else if (screen_event_type == SCREEN_EVENT_MTOUCH_MOVE) {
        int delta_x;
        int delta_y;

        if (!state->browser_touch_active) {
            return false;
        }
        if (!browser_screen_to_web_point(state, screen_x, screen_y, &web_x, &web_y))
            return false;
        delta_x = web_x - state->browser_touch_last_x;
        delta_y = web_y - state->browser_touch_last_y;

        if (!state->browser_touch_moved) {
            int total_x = web_x - state->browser_touch_start_x;
            int total_y = web_y - state->browser_touch_start_y;
            if (total_x * total_x + total_y * total_y <
                    BROWSER_TOUCH_TAP_SLOP_PX * BROWSER_TOUCH_TAP_SLOP_PX) {
                return true; /* still a potential tap; ignore jitter */
            }
            state->browser_touch_moved = true;
            browser_touch_highlight_clear(0);
        }

        state->browser_touch_last_x = web_x;
        state->browser_touch_last_y = web_y;
        /* b86: a gesture must take exactly one WebKit input path. b85 sent
         * both touch motion and wheel motion for every move; the two paths
         * scrolled in opposite directions and fought over nested scrollers. */
        browser_dispatch_scroll(web_x, web_y, delta_x, delta_y, event_time);
    } else if (screen_event_type == SCREEN_EVENT_MTOUCH_RELEASE) {
        if (!state->browser_touch_active) {
            return false;
        }
        if (!browser_screen_to_web_point(state, screen_x, screen_y, &web_x, &web_y))
            return false;
        if (!state->browser_touch_moved &&
                now_ms() - state->browser_touch_start_ms <= BROWSER_TOUCH_TAP_MAX_MS) {
            browser_dispatch_click(state->browser_touch_start_x,
                    state->browser_touch_start_y, event_time);
            app_log("GATE9_TOUCH_TAP_CLICK web=%d,%d", state->browser_touch_start_x,
                    state->browser_touch_start_y);
        } else if (!state->browser_touch_moved) {
            browser_touch_highlight_clear(0);
            app_log("GATE9_TOUCH_LONG_IGNORED web=%d,%d held_ms=%lld",
                    state->browser_touch_start_x, state->browser_touch_start_y,
                    now_ms() - state->browser_touch_start_ms);
        } else {
            browser_touch_highlight_clear(0);
            app_log("GATE9_TOUCH_SCROLL_END web=%d,%d", web_x, web_y);
        }
        state->browser_touch_active = false;
        state->browser_touch_moved = false;
    } else {
        return false;
    }

    state->browser_last_web_x = web_x;
    state->browser_last_web_y = web_y;
    return true;
}

static bool browser_handle_touch_command(app_state_t *state, int type, int x, int y)
{
    if (!state->browser_ready || type != SCREEN_EVENT_MTOUCH_TOUCH) {
        return false;
    }

    if (y > 88) {
        return false;
    }

    if (x < 72) {
        browser_go_back(state);
    } else if (x < 144) {
        browser_go_forward(state);
    } else if (x < 216) {
        browser_reload(state);
    } else if (x < 300) {
        browser_apply_profile(state, (state->browser_profile + 1) % 3);
        set_browser_status(state, "Profile %d", browser_profile_size(state->browser_profile));
    } else {
        state->url_editing = true;
        set_browser_status(state, "Editing URL");
    }

    app_log("GATE5_TOUCH_COMMAND x=%d y=%d profile=%d editing=%d",
            x, y, state->browser_profile, state->url_editing ? 1 : 0);
    return true;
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
    int key_flags = 0;
    int key_sym = 0;
    int key_cap = 0;
    int key_alternate_sym = 0;
    int key_modifiers = 0;
    bool touch_command_handled = false;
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
        touch_command_handled = browser_handle_touch_command(state, type, position[0], position[1]);
        if (!touch_command_handled) {
            browser_dispatch_content_touch(state, type, position[0], position[1], touch_id);
        }
        break;
    case SCREEN_EVENT_MTOUCH_MOVE:
        state->moves++;
        state->last_x = position[0];
        state->last_y = position[1];
        state->last_gl_y = state->screen_height - position[1];
        state->last_touch_id = touch_id;
        state->last_touch_type = touch_type;
        state->last_pressure = pressure;
        browser_dispatch_content_touch(state, type, position[0], position[1], touch_id);
        break;
    case SCREEN_EVENT_MTOUCH_RELEASE:
        state->releases++;
        state->last_x = position[0];
        state->last_y = position[1];
        state->last_gl_y = state->screen_height - position[1];
        state->last_touch_id = touch_id;
        state->last_touch_type = touch_type;
        state->last_pressure = pressure;
        browser_dispatch_content_touch(state, type, position[0], position[1], touch_id);
        break;
    case SCREEN_EVENT_KEYBOARD:
        state->keys++;
        screen_get_event_property_iv(screen_event, SCREEN_PROPERTY_KEY_FLAGS, &key_flags);
        screen_get_event_property_iv(screen_event, SCREEN_PROPERTY_KEY_SYM, &key_sym);
        screen_get_event_property_iv(screen_event, SCREEN_PROPERTY_KEY_CAP, &key_cap);
        screen_get_event_property_iv(screen_event, SCREEN_PROPERTY_KEY_ALTERNATE_SYM, &key_alternate_sym);
        screen_get_event_property_iv(screen_event, SCREEN_PROPERTY_KEY_MODIFIERS, &key_modifiers);
        browser_handle_keyboard(state, key_flags, key_sym, key_cap, key_alternate_sym,
                key_modifiers);
        break;
    case SCREEN_EVENT_CREATE: {
        /* b40: a window joined our group (the WebProcess webview). Historic
         * logs show no touch has EVER reached the app while the webview is
         * up, despite the backend setting sensitivity NEVER on its side.
         * Read the effective value back and force it from the group owner. */
        screen_window_t child_window = NULL;
        int sens_before = -1;
        int sens_after = -1;
        int child_zorder = -1;
        int set_rc = -1;
        int never = SCREEN_SENSITIVITY_NEVER;

        g_native_overlay_dirty = true;
        g_native_surface_check_pending = true;

        if (screen_get_event_property_pv(screen_event, SCREEN_PROPERTY_WINDOW,
                    (void **)&child_window) != 0 || !child_window) {
            app_log("GATE9_FOREIGN_WINDOW_CREATE no window handle errno=%d", errno);
            break;
        }
        if (child_window == bbutil_screen_window()) {
            break;
        }
        screen_get_window_property_iv(child_window, SCREEN_PROPERTY_SENSITIVITY, &sens_before);
        screen_get_window_property_iv(child_window, SCREEN_PROPERTY_ZORDER, &child_zorder);
        set_rc = screen_set_window_property_iv(child_window, SCREEN_PROPERTY_SENSITIVITY, &never);
        screen_get_window_property_iv(child_window, SCREEN_PROPERTY_SENSITIVITY, &sens_after);
        app_log("GATE9_FOREIGN_WINDOW_CREATE window=%p zorder=%d sens_before=%d set_rc=%d errno=%d sens_after=%d",
                (void *)child_window, child_zorder, sens_before, set_rc,
                set_rc != 0 ? errno : 0, sens_after);
        browser_register_web_window(state, child_window);
        break;
    }
    default:
        break;
    }

    if (!state->browser_ready) {
        g_native_overlay_dirty = true;
    }

    /* b88: raw MOVE logging used to format and buffer 100+ lines/sec while
     * scrolling. Preserve down/up evidence and sample MOVE at 1Hz. */
    if ((type == SCREEN_EVENT_MTOUCH_PRETOUCH ||
             type == SCREEN_EVENT_MTOUCH_TOUCH ||
             type == SCREEN_EVENT_MTOUCH_RELEASE) ||
            (type == SCREEN_EVENT_MTOUCH_MOVE &&
             (g_touch_move_last_log_ms <= 0 ||
              now_ms() - g_touch_move_last_log_ms >= 1000))) {
        if (type == SCREEN_EVENT_MTOUCH_MOVE) {
            g_touch_move_last_log_ms = now_ms();
        }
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
    state->browser_mode = BROWSER_MODE_COMPAT_JS;
    snprintf(state->browser_ua, sizeof(state->browser_ua), "%s", BROWSER_MOBILE_UA);
    snprintf(state->browser_url, sizeof(state->browser_url), "%s", BROWSER_DEFAULT_URL);
    snprintf(state->browser_committed_url, sizeof(state->browser_committed_url), "%s", BROWSER_DEFAULT_URL);
    snprintf(state->browser_status, sizeof(state->browser_status), "Starting");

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
    configure_native_overlay_window();

    g_font = bbutil_load_font(BBUTIL_DEFAULT_FONT, 18, 72);
    if (!g_font) {
        app_log("bbutil_load_font failed; continuing without text");
    } else {
        app_log("font loaded");
    }
    g_indicator_font = bbutil_load_font_with_extra_glyph(BB10_INDICATOR_FONT,
            18, 72, 0xd55c);
    app_log("GATE9_IME_INDICATOR_FONT loaded=%d path=%s glyph=U+D55C cell=24",
            g_indicator_font ? 1 : 0, BB10_INDICATOR_FONT);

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

    if (virtualkeyboard_request_events(0) != BPS_SUCCESS) {
        app_log("virtualkeyboard_request_events failed (continuing)");
    } else {
        app_log("virtualkeyboard events requested");
    }

    navigator_rotation_lock(false);
    app_log("rotation unlocked");

    return EXIT_SUCCESS;
}

static void shutdown_native_shell(void)
{
    app_log("shutdown start");
    screen_stop_events(g_screen_context);

    if (g_wpe_renderer_target && g_wpe_renderer_backend_egl_target_destroy_fn) {
        g_wpe_renderer_backend_egl_target_destroy_fn(g_wpe_renderer_target);
        g_wpe_renderer_target = NULL;
    }

    if (g_wpe_renderer_backend && g_wpe_renderer_backend_egl_destroy_fn) {
        g_wpe_renderer_backend_egl_destroy_fn(g_wpe_renderer_backend);
        g_wpe_renderer_backend = NULL;
    }

    if (g_wpe_html_smoke.renderer_fd >= 0) {
        close(g_wpe_html_smoke.renderer_fd);
        g_wpe_html_smoke.renderer_fd = -1;
    }

    if (g_font) {
        bbutil_destroy_font(g_font);
        g_font = NULL;
    }
    if (g_indicator_font) {
        bbutil_destroy_font(g_indicator_font);
        g_indicator_font = NULL;
    }
    if (g_native_input_context) {
        g_object_unref(g_native_input_context);
        g_native_input_context = NULL;
    }

    bbutil_terminate();
    bps_shutdown();

    if (g_screen_context) {
        screen_destroy_context(g_screen_context);
        g_screen_context = NULL;
    }
}

/* GLES2 core lacks these; values match GL_EXT_unpack_subimage. */
#ifndef GL_UNPACK_ROW_LENGTH_EXT
#define GL_UNPACK_ROW_LENGTH_EXT 0x0CF2
#endif
#ifndef GL_UNPACK_SKIP_ROWS_EXT
#define GL_UNPACK_SKIP_ROWS_EXT 0x0CF3
#endif
#ifndef GL_UNPACK_SKIP_PIXELS_EXT
#define GL_UNPACK_SKIP_PIXELS_EXT 0x0CF4
#endif

/* Controlled reproduction of the suspected GPU-driver kill: partial-rect
 * glTexSubImage2D uploads with cairo-style padded strides through
 * GL_EXT_unpack_subimage, exercised from the app's own GL context with no
 * WebKit involved. Enabled via gl-repro.txt=on; diagnostic output follows the
 * b77 buffered logging policy. Surviving 20k iterations argues against the
 * driver bug.
 * Returns true when the repro ran (browser startup is skipped). */
static bool run_gl_upload_repro(app_state_t *state)
{
    static unsigned char source_buffer[600 * 4 * 640];
    static const int widths[] = { 37, 101, 253, 509, 511, 127, 63, 255 };
    char config_buf[64];
    const char *config_source = NULL;
    const unsigned char *extensions;
    int has_unpack;
    GLuint texture = 0;
    GLuint fbo = 0;
    unsigned iteration = 0;
    size_t i;

    bool full_rect_mode;
    bool skip_readpixels;

    if (!read_config_text(LOG_DIR "/gl-repro.txt", "data/gl-repro.txt",
                config_buf, sizeof(config_buf), &config_source)) {
        return false;
    }
    /* Modes isolate the driver-kill ingredient:
     *   on/partial : sub-rect uploads (+unpack ext) + readpixels  [proven fatal]
     *   full       : full-tile uploads only, same rate — if this SURVIVES,
     *                the sub-rect destination is the killer
     *   noread     : sub-rect uploads without readpixels — isolates readback */
    full_rect_mode = strcasecmp(config_buf, "full") == 0;
    skip_readpixels = strcasecmp(config_buf, "noread") == 0;
    if (!full_rect_mode && !skip_readpixels && !browser_text_is_true(config_buf) &&
            strcasecmp(config_buf, "partial") != 0 &&
            strcasecmp(config_buf, "alloc") != 0) {
        return false;
    }

    extensions = glGetString(GL_EXTENSIONS);
    has_unpack = extensions &&
        strstr((const char *)extensions, "GL_EXT_unpack_subimage") != NULL;
    app_log("GATE10_GLREPRO_START unpack_ext=%d mode=%s full_rect=%d skip_read=%d",
            has_unpack, config_buf, full_rect_mode ? 1 : 0, skip_readpixels ? 1 : 0);
    set_browser_status(state, "GL repro running...");
    render_status(state);

    /* alloc mode: the real browser death is glTexImage2D returning 0x505 on
     * fresh textures once ~29 live — reproduce by allocating many textures
     * and record the exact live-count / width where allocation starts to
     * fail, without any WebKit. */
    if (strcasecmp(config_buf, "alloc") == 0) {
        static GLuint textures[512];
        int alloc_widths[] = { 512, 256, 128, 64, 512, 256, 512, 128 };
        GLint max_tex = 0;
        int n;

        glGetIntegerv(GL_MAX_TEXTURE_SIZE, &max_tex);
        app_log("GATE10_ALLOC_START max_texture_size=%d", max_tex);
        for (n = 0; n < 512 && !state->exit_requested; ++n) {
            int w = alloc_widths[n % 8];
            int h = 16 + (n % 500);
            unsigned err_gen;
            unsigned err_img;

            glGenTextures(1, &textures[n]);
            err_gen = glGetError();
            glBindTexture(GL_TEXTURE_2D, textures[n]);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
            glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
            err_img = glGetError();
            app_log("GATE10_ALLOC n=%d w=%d h=%d id=%u gen_err=0x%x img_err=0x%x",
                    n, w, h, textures[n], err_gen, err_img);
            if (err_img != 0) {
                app_log("GATE10_ALLOC_FIRST_FAIL n=%d w=%d h=%d img_err=0x%x live_before=%d",
                        n, w, h, err_img, n);
                break;
            }
            usleep(20000);
        }
        app_log("GATE10_ALLOC_DONE allocated=%d", n);
        set_browser_status(state, "GL alloc probe done: %d textures", n);
        return true;
    }

    for (i = 0; i < sizeof(source_buffer); ++i) {
        source_buffer[i] = (unsigned char)(i * 31u);
    }

    glGenTextures(1, &texture);
    glBindTexture(GL_TEXTURE_2D, texture);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 512, 512, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
    glGenFramebuffers(1, &fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
    app_log("GATE10_GLREPRO_SETUP fbo_status=0x%x err=0x%x",
            glCheckFramebufferStatus(GL_FRAMEBUFFER), glGetError());

    for (iteration = 0; iteration < 20000 && !state->exit_requested; ++iteration) {
        int width = full_rect_mode ? 512 : widths[iteration % 8];
        int height = full_rect_mode ? 512 : 16 + (int)(iteration % 64);
        int stride_px = (int)(((unsigned)(width * 4) + 31u) & ~31u) / 4;
        int x = full_rect_mode ? 0 : (int)(iteration % 400);
        int y = full_rect_mode ? 0 : (int)((iteration * 7) % 400);
        int skip_rows = full_rect_mode ? 0 : (int)(iteration % 3);
        int skip_pixels = full_rect_mode ? 0 : (int)(iteration % 5);
        unsigned char pixel[4] = { 0, 0, 0, 0 };
        unsigned gl_error;

        if (has_unpack && !full_rect_mode) {
            glPixelStorei(GL_UNPACK_ROW_LENGTH_EXT, stride_px);
            glPixelStorei(GL_UNPACK_SKIP_ROWS_EXT, skip_rows);
            glPixelStorei(GL_UNPACK_SKIP_PIXELS_EXT, skip_pixels);
        }
        glTexSubImage2D(GL_TEXTURE_2D, 0, x, y, width, height,
                GL_RGBA, GL_UNSIGNED_BYTE, source_buffer);
        if (has_unpack && !full_rect_mode) {
            glPixelStorei(GL_UNPACK_ROW_LENGTH_EXT, 0);
            glPixelStorei(GL_UNPACK_SKIP_ROWS_EXT, 0);
            glPixelStorei(GL_UNPACK_SKIP_PIXELS_EXT, 0);
        }
        if (!skip_readpixels) {
            /* Force the driver to actually resolve the upload. */
            glReadPixels(x, y, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, pixel);
        }
        gl_error = glGetError();

        if (gl_error != 0 || iteration < 200 || (iteration % 100) == 0) {
            app_log("GATE10_GLREPRO iter=%u w=%d h=%d stride_px=%d skip=%d,%d err=0x%x px=%02x%02x%02x%02x",
                    iteration, width, height, stride_px, skip_rows, skip_pixels,
                    gl_error, pixel[0], pixel[1], pixel[2], pixel[3]);
        }
    }

    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    glDeleteFramebuffers(1, &fbo);
    glDeleteTextures(1, &texture);
    app_log("GATE10_GLREPRO_DONE iterations=%u survived=1", iteration);
    set_browser_status(state, "GL repro survived %u iterations", iteration);
    return true;
}

int main(int argc, char *argv[])
{
    (void)argc;
    (void)argv;

    open_app_logs();

    /* b52: single-instance guard. A second concurrent instance attaching its
     * GL context while the first is compositing is a proven phone-killer
     * (11:37 double-launch reset). fcntl locks die with the process, so a
     * crashed instance never wedges the lock. */
    {
        struct flock fl;
        int lock_fd = open("data/instance.lock", O_CREAT | O_RDWR, 0644);
        if (lock_fd >= 0) {
            memset(&fl, 0, sizeof(fl));
            fl.l_type = F_WRLCK;
            fl.l_whence = SEEK_SET;
            {
                /* b57: a close-then-reopen races the dying instance for the
                 * lock; wait up to 3s before concluding another instance is
                 * genuinely alive. */
                int lock_tries = 0;
                while (fcntl(lock_fd, F_SETLK, &fl) != 0 && lock_tries < 30) {
                    lock_tries++;
                    usleep(100000);
                }
                if (lock_tries >= 30) {
                    app_log("GATE0_SECOND_INSTANCE lock held after 3s (errno=%d) - exiting before any GL",
                            errno);
                    close_app_logs();
                    return EXIT_SUCCESS;
                }
                if (lock_tries > 0) {
                    app_log("GATE0_INSTANCE_LOCK acquired after %d retries", lock_tries);
                }
            }
            /* keep lock_fd open for the process lifetime */
            app_log("GATE0_INSTANCE_LOCK acquired fd=%d", lock_fd);
        } else {
            app_log("GATE0_INSTANCE_LOCK open failed errno=%d (continuing)", errno);
        }
    }

    reset_wpe_child_logs();
    install_crash_signal_handlers();
    app_log("main start argc=%d", argc);
    runtime_config_initialize();
    app_log("GATE0_RUNTIME_CONFIG profile=%s safe_mode=%d shared_entries=%u sandbox_entries=%u shared_path=%s sandbox_path=%s",
            g_runtime_profile, g_runtime_safe_mode ? 1 : 0,
            (unsigned)g_runtime_env_shared_count,
            (unsigned)g_runtime_env_sandbox_count,
            RUNTIME_ENV_FILE, SANDBOX_RUNTIME_ENV_FILE);
    flush_runtime_logs_if_due(true);
    if (initialize_native_shell(&g_state) != EXIT_SUCCESS) {
        shutdown_native_shell();
        close_app_logs();
        return EXIT_FAILURE;
    }
    app_log("GATE0_STARTUP_CHECKPOINT stage=native-shell-ready");
    flush_runtime_logs_if_due(true);

    query_surface_size(&g_state);
    g_native_surface_check_pending = false;
    set_browser_status(&g_state, "Loading browser runtime...");
    present_native_overlay(&g_state, true);
    app_log("GATE0_NATIVE_LOADING_FRAME before_prefault=1");
    flush_runtime_logs_if_due(true);

    browser_prefault_runtime();
    app_log("GATE0_STARTUP_CHECKPOINT stage=prefault-ready");
    flush_runtime_logs_if_due(true);
    configure_wpe_child_environment();
    run_nettle_benchmark_if_requested();
    app_log("GATE0_STARTUP_CHECKPOINT stage=child-env-ready");
    flush_runtime_logs_if_due(true);
    set_browser_status(&g_state, "Starting WebKit...");
    present_native_overlay(&g_state, true);
    app_log("first frame rendered before jsc smoke");

    if (run_gl_upload_repro(&g_state)) {
        /* Pure-GL driver reproduction ran instead of the browser: keep the
         * shell alive so the operator can read the on-screen verdict. */
        present_native_overlay(&g_state, true);
    } else {

    if (g_startup_smoke_enabled) {
        run_jsc_runtime_smoke(&g_state);
    } else {
        snprintf(g_state.jsc_status, sizeof(g_state.jsc_status),
                "skipped (startup-smoke.txt=on to run)");
        app_log("GATE3_JSC_SMOKE_SKIPPED production-startup");
    }
    present_native_overlay(&g_state, true);
    app_log("post-jsc frame rendered");
    flush_runtime_logs_if_due(true);

    app_log("GATE0_STARTUP_CHECKPOINT stage=wpe-loader-enter");
    flush_runtime_logs_if_due(true);
    run_wpe_loader_smoke(&g_state);
    app_log("GATE0_STARTUP_CHECKPOINT stage=wpe-loader-return");
    flush_runtime_logs_if_due(true);
    browser_start_gate5(&g_state);
    app_log("GATE0_STARTUP_CHECKPOINT stage=gate5-return");
    flush_runtime_logs_if_due(true);
    }
    present_native_overlay(&g_state, true);
    app_log("post-wpe frame rendered");
    flush_runtime_logs_if_due(true);

    while (!g_state.exit_requested) {
        bps_event_t *event = NULL;
        int events_processed = 0;

        g_native_loop_count++;

        for (;;) {
            int wait_ms = events_processed == 0 ? 16 : 0;

            if (bps_get_event(&event, wait_ms) != BPS_SUCCESS) {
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
            } else if (domain == virtualkeyboard_get_domain()) {
                g_native_overlay_dirty = true;
                g_native_surface_check_pending = true;
                /* b60: the system keyboard is another GL client; pause our
                 * compositor while it animates so the driver never juggles
                 * both under load (the search-box-tap death). */
                if (code == VIRTUALKEYBOARD_EVENT_VISIBLE ||
                        code == VIRTUALKEYBOARD_EVENT_HIDDEN) {
                    app_log("GATE9_VKB_EVENT code=%d quiesce=800ms", code);
                    browser_governor_suspend_page(&g_state, device_free_memory_mb());
                    g_state.browser_vkb_resume_ms = now_ms() + 800;
                }
            } else if (domain == navigator_get_domain()) {
                g_native_overlay_dirty = true;
                g_native_surface_check_pending = true;
                app_log("NAVIGATOR_EVENT code=%d", code);
                if (code == NAVIGATOR_CHILD_CARD_CLOSED &&
                        browser_handle_file_picker_event(event)) {
                    app_log("GATE9_FILE_CHOOSER_EVENT handled=1");
                } else if (code == NAVIGATOR_EXIT) {
                    app_log("NAVIGATOR_EXIT_RECEIVED");
                    g_state.exit_requested = true;
                }
            }

            events_processed++;
            if (events_processed >= 32) {
                break;
            }
        }

        pump_glib_main_context("main-loop", 2);
        browser_refresh_title(&g_state);
        browser_refresh_load_progress(&g_state);
        browser_probe_loading_paint(&g_state);
        browser_log_loading_heartbeat(&g_state);
        browser_probe_performance_followup(&g_state);
        /* b62: the DOM probe/dump machinery serialized the whole page
         * (300KB+ outerHTML) via JS repeatedly — a heavy periodic CPU/heap
         * spike that both slowed the page and is a prime suspect for the
         * healthy-page kernel panic. It was debug instrumentation; gate it
         * entirely behind dom-probe.txt so a normal session never runs it. */
        if (g_browser_dom_debug_enabled) {
            browser_probe_dom_progress(&g_state);
            browser_probe_dom_post_load(&g_state);
        }
        g_state.browser_repaint_nudge_pending = false;
        browser_check_load_timeout(&g_state);
        browser_check_poisoned_session(&g_state);
        browser_check_storm(&g_state);
        browser_update_idle_pacing(&g_state);
        if (g_state.browser_vkb_resume_ms > 0 && now_ms() >= g_state.browser_vkb_resume_ms) {
            g_state.browser_vkb_resume_ms = 0;
            browser_governor_resume_page(&g_state, "drain-stopped");
        }
        browser_check_memory_guard(&g_state);
        if (g_native_surface_check_pending) {
            query_surface_size(&g_state);
            g_native_surface_check_pending = false;
        }
        present_native_overlay(&g_state, false);
        log_native_overlay_stats_if_due();
        flush_runtime_logs_if_due(false);
    }

    /* b59: quiesce before exit — stop the compositor (activity-state) and
     * drain briefly so less in-flight GL is orphaned when the process dies.
     * Unlike the removed b54 unref-teardown this uses only the suspend path
     * that has run safely hundreds of times. */
    if (g_state.browser_ready) {
        browser_governor_suspend_page(&g_state, device_free_memory_mb());
        {
            long long quiesce_start = now_ms();
            while (now_ms() - quiesce_start < 400) {
                pump_glib_main_context("exit-quiesce", 2);
                usleep(50000);
            }
        }
        app_log("GATE9_EXIT_QUIESCE done");
    }
    if (g_webkit_file_chooser_request) {
        if (g_webkit_file_chooser_request_cancel_fn) {
            g_webkit_file_chooser_request_cancel_fn(g_webkit_file_chooser_request);
        }
        g_object_unref(g_webkit_file_chooser_request);
        g_webkit_file_chooser_request = NULL;
    }
    shutdown_native_shell();
    close_app_logs();
    return EXIT_SUCCESS;
}
