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

#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "bbutil.h"

#define APP_NAME "BB10Browser"
#define APP_VERSION "0.1.0"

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
    int screen_width;
    int screen_height;
    bool exit_requested;
    port_gate_t gate;
} app_state_t;

static screen_context_t g_screen_context;
static font_t *g_font;
static app_state_t g_state;

static const char *gate_name(port_gate_t gate)
{
    switch (gate) {
    case PORT_GATE_NATIVE_SCREEN:
        return "Native Screen/EGL smoke";
    case PORT_GATE_JSC:
        return "Next: JavaScriptCore CLI";
    case PORT_GATE_WPE:
        return "Next: WebCore/WPE minimal";
    case PORT_GATE_NETWORK:
        return "Next: HTTPS/TLS checks";
    case PORT_GATE_PRODUCT:
        return "Next: single-tab shell";
    default:
        return "Unknown";
    }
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

    snprintf(line, sizeof(line), "Gate: %s", gate_name(state->gate));
    draw_line(line, 28, state->screen_height - 196, 0.75f, 1.0f, 0.68f);

    snprintf(line, sizeof(line), "Surface: %dx%d", state->screen_width, state->screen_height);
    draw_line(line, 28, state->screen_height - 236, 0.86f, 0.89f, 0.92f);

    snprintf(line, sizeof(line), "Touch: %d down / %d move / %d up, last=%d,%d",
            state->touches, state->moves, state->releases, state->last_x, state->last_y);
    draw_line(line, 28, state->screen_height - 276, 0.86f, 0.89f, 0.92f);

    snprintf(line, sizeof(line), "Keys: %d", state->keys);
    draw_line(line, 28, state->screen_height - 316, 0.86f, 0.89f, 0.92f);

    draw_line("Tap to cycle porting gate. Swipe/keyboard events stay in this shell.", 28, 80, 0.68f, 0.74f, 0.8f);

    bbutil_swap();
}

static void handle_screen_event(bps_event_t *event, app_state_t *state)
{
    screen_event_t screen_event = screen_event_get_event(event);
    int type = 0;
    int position[2] = { 0, 0 };

    screen_get_event_property_iv(screen_event, SCREEN_PROPERTY_TYPE, &type);
    screen_get_event_property_iv(screen_event, SCREEN_PROPERTY_POSITION, position);

    switch (type) {
    case SCREEN_EVENT_MTOUCH_TOUCH:
        state->touches++;
        state->last_x = position[0];
        state->last_y = position[1];
        state->gate = (port_gate_t)((state->gate + 1) % (PORT_GATE_PRODUCT + 1));
        break;
    case SCREEN_EVENT_MTOUCH_MOVE:
        state->moves++;
        state->last_x = position[0];
        state->last_y = position[1];
        break;
    case SCREEN_EVENT_MTOUCH_RELEASE:
        state->releases++;
        state->last_x = position[0];
        state->last_y = position[1];
        break;
    case SCREEN_EVENT_KEYBOARD:
        state->keys++;
        break;
    default:
        break;
    }
}

static int initialize_native_shell(app_state_t *state)
{
    memset(state, 0, sizeof(*state));
    state->gate = PORT_GATE_NATIVE_SCREEN;

    if (screen_create_context(&g_screen_context, 0) != 0) {
        perror("screen_create_context");
        return EXIT_FAILURE;
    }

    if (bps_initialize() != BPS_SUCCESS) {
        fprintf(stderr, "bps_initialize failed\n");
        return EXIT_FAILURE;
    }

    if (bbutil_init_egl(g_screen_context) != EXIT_SUCCESS) {
        fprintf(stderr, "bbutil_init_egl failed\n");
        return EXIT_FAILURE;
    }

    query_surface_size(state);

    g_font = bbutil_load_font(BBUTIL_DEFAULT_FONT, 18, 72);
    if (!g_font) {
        fprintf(stderr, "bbutil_load_font failed; continuing without text\n");
    }

    if (screen_request_events(g_screen_context) != BPS_SUCCESS) {
        fprintf(stderr, "screen_request_events failed\n");
        return EXIT_FAILURE;
    }

    if (navigator_request_events(0) != BPS_SUCCESS) {
        fprintf(stderr, "navigator_request_events failed\n");
        return EXIT_FAILURE;
    }

    navigator_rotation_lock(false);

    return EXIT_SUCCESS;
}

static void shutdown_native_shell(void)
{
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

    if (initialize_native_shell(&g_state) != EXIT_SUCCESS) {
        shutdown_native_shell();
        return EXIT_FAILURE;
    }

    while (!g_state.exit_requested) {
        bps_event_t *event = NULL;

        for (;;) {
            if (bps_get_event(&event, 0) != BPS_SUCCESS) {
                fprintf(stderr, "bps_get_event failed\n");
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
    }

    shutdown_native_shell();
    return EXIT_SUCCESS;
}
