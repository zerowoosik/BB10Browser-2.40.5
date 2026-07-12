#!/usr/bin/env bash
# Runtime-selectable Soup2 connection limits, RAM-only WebCore resource cache,
# opt-in native network timing, and opt-in RAM-routed IPC startup tracing.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
network="${webkit_source}/Source/WebCore/platform/network/soup/SoupNetworkSession.cpp"
webprocess="${webkit_source}/Source/WebKit/WebProcess/WebProcess.cpp"
ipc="${webkit_source}/Source/WebKit/Platform/IPC/unix/ConnectionUnix.cpp"

for file in "${network}" "${webprocess}" "${ipc}"; do
    [[ -f "${file}" ]] || { echo "missing source: ${file}" >&2; exit 1; }
done

if ! grep -q 'BB10BROWSER_SOUP_RUNTIME_TUNING_V1' "${network}"; then
python3 - "${network}" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()

namespace_anchor = "namespace WebCore {\n"
support = r'''

// BB10BROWSER_SOUP_RUNTIME_TUNING_V1: keep the proven Soup2 defaults unless
// the app supplies bounded integer knobs. Native timing is opt-in and writes
// one summary per request to the NetworkProcess RAM-routed stderr log.
static int bb10SoupEnvInt(const char* name, int fallback, int minimum, int maximum)
{
    const char* value = g_getenv(name);
    if (!value || !value[0])
        return fallback;
    char* end = nullptr;
    gint64 parsed = g_ascii_strtoll(value, &end, 10);
    if (end == value || *end || parsed < minimum || parsed > maximum)
        return fallback;
    return static_cast<int>(parsed);
}

static bool bb10SoupNetworkTraceEnabled()
{
    const char* value = g_getenv("BB10_WPE_NETWORK_TRACE");
    return value && value[0] == '1';
}

struct BB10SoupRequestTrace {
    gint64 queuedUS;
    gint64 startedUS;
    gint64 resolvingUS;
    gint64 resolvedUS;
    gint64 connectingUS;
    gint64 connectedUS;
    gint64 tlsHandshakingUS;
    gint64 tlsHandshakedUS;
};

static BB10SoupRequestTrace* bb10SoupRequestTrace(SoupMessage* message)
{
    return static_cast<BB10SoupRequestTrace*>(
        g_object_get_data(G_OBJECT(message), "bb10-soup-request-trace"));
}

static long long bb10SoupElapsedMS(gint64 start, gint64 end)
{
    return start > 0 && end >= start ? static_cast<long long>((end - start) / 1000) : -1;
}

static void bb10SoupNetworkEvent(SoupMessage* message, GSocketClientEvent event,
    GIOStream*, gpointer)
{
    BB10SoupRequestTrace* trace = bb10SoupRequestTrace(message);
    if (!trace)
        return;
    gint64 now = g_get_monotonic_time();
    switch (event) {
    case G_SOCKET_CLIENT_RESOLVING:
        if (!trace->resolvingUS)
            trace->resolvingUS = now;
        break;
    case G_SOCKET_CLIENT_RESOLVED:
        trace->resolvedUS = now;
        break;
    case G_SOCKET_CLIENT_CONNECTING:
        if (!trace->connectingUS)
            trace->connectingUS = now;
        break;
    case G_SOCKET_CLIENT_CONNECTED:
        trace->connectedUS = now;
        break;
    case G_SOCKET_CLIENT_TLS_HANDSHAKING:
        if (!trace->tlsHandshakingUS)
            trace->tlsHandshakingUS = now;
        break;
    case G_SOCKET_CLIENT_TLS_HANDSHAKED:
        trace->tlsHandshakedUS = now;
        break;
    default:
        break;
    }
}

static void bb10SoupRequestQueued(SoupSession*, SoupMessage* message, gpointer)
{
    auto* trace = g_new0(BB10SoupRequestTrace, 1);
    trace->queuedUS = g_get_monotonic_time();
    g_object_set_data_full(G_OBJECT(message), "bb10-soup-request-trace", trace, g_free);
    g_signal_connect(message, "network-event", G_CALLBACK(bb10SoupNetworkEvent), nullptr);
}

static void bb10SoupRequestStarted(SoupSession*, SoupMessage* message, SoupSocket*, gpointer)
{
    BB10SoupRequestTrace* trace = bb10SoupRequestTrace(message);
    if (trace && !trace->startedUS)
        trace->startedUS = g_get_monotonic_time();
}

static void bb10SoupRequestUnqueued(SoupSession*, SoupMessage* message, gpointer)
{
    BB10SoupRequestTrace* trace = bb10SoupRequestTrace(message);
    if (!trace)
        return;
    gint64 now = g_get_monotonic_time();
    SoupURI* uri = soup_message_get_uri(message);
    const char* host = uri ? soup_uri_get_host(uri) : "";
    bool reused = !trace->resolvingUS && !trace->connectingUS && !trace->tlsHandshakingUS;
    g_printerr("[WEBKIT] bb10Net method=%s host=%s status=%u queue_ms=%lld dns_ms=%lld tcp_ms=%lld tls_ms=%lld total_ms=%lld reused=%d\n",
        message->method ? message->method : "", host ? host : "", message->status_code,
        bb10SoupElapsedMS(trace->queuedUS, trace->startedUS),
        bb10SoupElapsedMS(trace->resolvingUS, trace->resolvedUS),
        bb10SoupElapsedMS(trace->connectingUS, trace->connectedUS),
        bb10SoupElapsedMS(trace->tlsHandshakingUS, trace->tlsHandshakedUS),
        bb10SoupElapsedMS(trace->queuedUS, now), reused ? 1 : 0);
}
'''
if namespace_anchor not in text:
    raise SystemExit("Soup namespace anchor not found")
text = text.replace(namespace_anchor, namespace_anchor + support, 1)

old_limits = '''    static const int maxConnections = 17;
    static const int maxConnectionsPerHost = 6;
'''
new_limits = '''    int maxConnections = bb10SoupEnvInt("BB10_WPE_MAX_CONNECTIONS_TOTAL", 17, 8, 128);
    int maxConnectionsPerHost = bb10SoupEnvInt("BB10_WPE_MAX_CONNECTIONS_PER_HOST", 6, 1, 32);
    if (maxConnections < maxConnectionsPerHost)
        maxConnections = maxConnectionsPerHost;
'''
if old_limits not in text:
    raise SystemExit("Soup connection limit anchor not found")
text = text.replace(old_limits, new_limits, 1)

session_anchor = '''    m_soupSession = adoptGRef(soup_session_new_with_options(
        "max-conns", maxConnections,
        "max-conns-per-host", maxConnectionsPerHost,
        "timeout", 0,
        nullptr));
'''
session_replacement = session_anchor + '''
    bool bb10Trace = bb10SoupNetworkTraceEnabled();
    g_printerr("[WEBKIT] bb10NetworkConfig max_total=%d max_per_host=%d trace=%d\\n",
        maxConnections, maxConnectionsPerHost, bb10Trace ? 1 : 0);
    if (bb10Trace) {
        g_signal_connect(m_soupSession.get(), "request-queued", G_CALLBACK(bb10SoupRequestQueued), nullptr);
        g_signal_connect(m_soupSession.get(), "request-started", G_CALLBACK(bb10SoupRequestStarted), nullptr);
        g_signal_connect(m_soupSession.get(), "request-unqueued", G_CALLBACK(bb10SoupRequestUnqueued), nullptr);
    }
'''
if session_anchor not in text:
    raise SystemExit("Soup session creation anchor not found")
text = text.replace(session_anchor, session_replacement, 1)
open(path, "w", encoding="utf-8").write(text)
print("Patched Soup runtime limits and opt-in native timing.")
PY
else
    echo "Soup runtime tuning already applied."
fi

# V1 was written against Soup2's public structs and constructor. Keep the
# same runtime knobs and optional trace on API 2.0, but use the shared
# SoupVersioning accessors and Soup3's GObject construction path.
if ! grep -q 'BB10BROWSER_SOUP3_RUNTIME_TUNING_V2' "${network}"; then
python3 - "${network}" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()

old_started = '''static void bb10SoupRequestStarted(SoupSession*, SoupMessage* message, SoupSocket*, gpointer)
{
    BB10SoupRequestTrace* trace = bb10SoupRequestTrace(message);
    if (trace && !trace->startedUS)
        trace->startedUS = g_get_monotonic_time();
}
'''
new_started = '''#if USE(SOUP2)
static void bb10SoupRequestStarted(SoupSession*, SoupMessage* message, SoupSocket*, gpointer)
{
    BB10SoupRequestTrace* trace = bb10SoupRequestTrace(message);
    if (trace && !trace->startedUS)
        trace->startedUS = g_get_monotonic_time();
}
#endif
'''
if old_started not in text:
    raise SystemExit("Soup request-started V1 anchor not found")
text = text.replace(old_started, new_started, 1)

old_uri = '''    SoupURI* uri = soup_message_get_uri(message);
    const char* host = uri ? soup_uri_get_host(uri) : "";
    bool reused = !trace->resolvingUS && !trace->connectingUS && !trace->tlsHandshakingUS;
    g_printerr("[WEBKIT] bb10Net method=%s host=%s status=%u queue_ms=%lld dns_ms=%lld tcp_ms=%lld tls_ms=%lld total_ms=%lld reused=%d\\n",
        message->method ? message->method : "", host ? host : "", message->status_code,
'''
new_uri = '''    auto* uri = soup_message_get_uri(message);
#if USE(SOUP2)
    const char* host = uri ? soup_uri_get_host(uri) : "";
#else
    const char* host = uri ? g_uri_get_host(uri) : "";
#endif
    bool reused = !trace->resolvingUS && !trace->connectingUS && !trace->tlsHandshakingUS;
    g_printerr("[WEBKIT] bb10Net method=%s host=%s status=%u queue_ms=%lld dns_ms=%lld tcp_ms=%lld tls_ms=%lld total_ms=%lld reused=%d\\n",
        soup_message_get_method(message) ? soup_message_get_method(message) : "", host ? host : "", soup_message_get_status(message),
'''
if old_uri not in text:
    raise SystemExit("Soup URI/status V1 anchor not found")
text = text.replace(old_uri, new_uri, 1)

old_session = '''    m_soupSession = adoptGRef(soup_session_new_with_options(
        "max-conns", maxConnections,
        "max-conns-per-host", maxConnectionsPerHost,
        "timeout", 0,
        nullptr));
'''
new_session = '''#if USE(SOUP2)
    m_soupSession = adoptGRef(soup_session_new_with_options(
        "max-conns", maxConnections,
        "max-conns-per-host", maxConnectionsPerHost,
        "timeout", 0,
        nullptr));
#else
    m_soupSession = adoptGRef(soup_session_new());
    g_object_set(m_soupSession.get(),
        "max-conns", maxConnections,
        "max-conns-per-host", maxConnectionsPerHost,
        "timeout", 0,
        nullptr);
#endif
'''
if old_session not in text:
    raise SystemExit("Soup session constructor V1 anchor not found")
text = text.replace(old_session, new_session, 1)

old_connect = '''        g_signal_connect(m_soupSession.get(), "request-queued", G_CALLBACK(bb10SoupRequestQueued), nullptr);
        g_signal_connect(m_soupSession.get(), "request-started", G_CALLBACK(bb10SoupRequestStarted), nullptr);
        g_signal_connect(m_soupSession.get(), "request-unqueued", G_CALLBACK(bb10SoupRequestUnqueued), nullptr);
'''
new_connect = '''        g_signal_connect(m_soupSession.get(), "request-queued", G_CALLBACK(bb10SoupRequestQueued), nullptr);
#if USE(SOUP2)
        g_signal_connect(m_soupSession.get(), "request-started", G_CALLBACK(bb10SoupRequestStarted), nullptr);
#endif
        g_signal_connect(m_soupSession.get(), "request-unqueued", G_CALLBACK(bb10SoupRequestUnqueued), nullptr);
'''
if old_connect not in text:
    raise SystemExit("Soup request signal V1 anchor not found")
text = text.replace(old_connect, new_connect, 1)

text += "\n// BB10BROWSER_SOUP3_RUNTIME_TUNING_V2\n"
open(path, "w", encoding="utf-8").write(text)
print("Upgraded Soup runtime knobs for Soup3/API 2.0 compatibility.")
PY
else
    echo "Soup3 runtime tuning compatibility already applied."
fi

# Soup3 exposes the connection-limit properties as G_PARAM_CONSTRUCT_ONLY.
# V2 created the session first and then called g_object_set(), which only
# emitted a warning and left Soup's defaults active. Both Soup2 and Soup3
# provide soup_session_new_with_options(), so pass the knobs at construction.
if ! grep -q 'BB10BROWSER_SOUP3_CONSTRUCT_LIMITS_V3' "${network}"; then
python3 - "${network}" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()

old = '''#if USE(SOUP2)
    m_soupSession = adoptGRef(soup_session_new_with_options(
        "max-conns", maxConnections,
        "max-conns-per-host", maxConnectionsPerHost,
        "timeout", 0,
        nullptr));
#else
    m_soupSession = adoptGRef(soup_session_new());
    g_object_set(m_soupSession.get(),
        "max-conns", maxConnections,
        "max-conns-per-host", maxConnectionsPerHost,
        "timeout", 0,
        nullptr);
#endif
'''
new = '''    m_soupSession = adoptGRef(soup_session_new_with_options(
        "max-conns", maxConnections,
        "max-conns-per-host", maxConnectionsPerHost,
        "timeout", 0,
        nullptr));
'''
if old not in text:
    raise SystemExit("Soup3 construct-only connection-limit anchor not found")
text = text.replace(old, new, 1)
text += "\n// BB10BROWSER_SOUP3_CONSTRUCT_LIMITS_V3\n"
open(path, "w", encoding="utf-8").write(text)
print("Moved Soup3 connection limits into SoupSession construction.")
PY
else
    echo "Soup3 construct-only connection limits already fixed."
fi

# BB10/QNX device validation of V3 found a startup deadlock before the first
# WebProcess was created: the UI process main thread and an internal WebKit
# thread waited on each other's mutex immediately after browser_start_gate5().
# The only runtime delta from the working build was passing Soup3's connection
# limits through soup_session_new_with_options(). Keep Soup2's proven knobs,
# but use Soup3's default constructor and its tested 17/6 defaults on QNX.
# Do not reintroduce Soup3 connection properties without a separate process-
# creation smoke test on both Q5 and Q20.
if ! grep -q 'BB10BROWSER_SOUP3_LIMITS_DISABLED_V4' "${network}"; then
python3 - "${network}" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()

old = '''    m_soupSession = adoptGRef(soup_session_new_with_options(
        "max-conns", maxConnections,
        "max-conns-per-host", maxConnectionsPerHost,
        "timeout", 0,
        nullptr));
'''
new = '''#if USE(SOUP2)
    m_soupSession = adoptGRef(soup_session_new_with_options(
        "max-conns", maxConnections,
        "max-conns-per-host", maxConnectionsPerHost,
        "timeout", 0,
        nullptr));
#else
    // Soup3 connection-limit construction deadlocks this QNX port during
    // WebProcess startup. Preserve the last device-tested constructor.
    maxConnections = 17;
    maxConnectionsPerHost = 6;
    m_soupSession = adoptGRef(soup_session_new());
#endif
'''
if old not in text:
    raise SystemExit("Soup3 V3 connection-limit anchor not found")
text = text.replace(old, new, 1)
text += "\n// BB10BROWSER_SOUP3_LIMITS_DISABLED_V4\n"
open(path, "w", encoding="utf-8").write(text)
print("Disabled deadlocking Soup3 connection-limit construction on QNX.")
PY
else
    echo "Soup3 QNX connection-limit rollback already applied."
fi

# Record the negotiated protocol only when the opt-in native network trace is
# enabled. This turns HTTP/2 validation into runtime evidence instead of
# inferring it merely from the libnghttp2 link closure.
if ! grep -q 'BB10BROWSER_SOUP3_HTTP_VERSION_TRACE_V3' "${network}"; then
python3 - "${network}" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = '''    bool reused = !trace->resolvingUS && !trace->connectingUS && !trace->tlsHandshakingUS;
    g_printerr("[WEBKIT] bb10Net method=%s host=%s status=%u queue_ms=%lld dns_ms=%lld tcp_ms=%lld tls_ms=%lld total_ms=%lld reused=%d\\n",
        soup_message_get_method(message) ? soup_message_get_method(message) : "", host ? host : "", soup_message_get_status(message),
        bb10SoupElapsedMS(trace->queuedUS, trace->startedUS),
'''
new = '''    bool reused = !trace->resolvingUS && !trace->connectingUS && !trace->tlsHandshakingUS;
#if USE(SOUP2)
    int httpVersion = -1;
    bool negotiatedH2 = false;
#else
    int httpVersion = static_cast<int>(soup_message_get_http_version(message));
    bool negotiatedH2 = httpVersion == static_cast<int>(SOUP_HTTP_2_0);
#endif
    g_printerr("[WEBKIT] bb10Net method=%s host=%s status=%u http=%d h2=%d queue_ms=%lld dns_ms=%lld tcp_ms=%lld tls_ms=%lld total_ms=%lld reused=%d\\n",
        soup_message_get_method(message) ? soup_message_get_method(message) : "", host ? host : "", soup_message_get_status(message),
        httpVersion, negotiatedH2 ? 1 : 0,
        bb10SoupElapsedMS(trace->queuedUS, trace->startedUS),
'''
if old not in text:
    raise SystemExit("Soup3 HTTP version trace anchor not found")
text = text.replace(old, new, 1)
text += "\n// BB10BROWSER_SOUP3_HTTP_VERSION_TRACE_V3\n"
open(path, "w", encoding="utf-8").write(text)
print("Added negotiated HTTP version to opt-in Soup trace.")
PY
else
    echo "Soup3 negotiated HTTP version trace already applied."
fi

if ! grep -q 'BB10BROWSER_MEMORY_RESOURCE_CACHE_V1' "${webprocess}"; then
python3 - "${webprocess}" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
include_anchor = '#include "config.h"\n'
include_block = include_anchor + '''
#if defined(__QNXNTO__)
#include <stdio.h>
#include <stdlib.h>
#endif
'''
if include_anchor not in text:
    raise SystemExit("WebProcess config include anchor not found")
text = text.replace(include_anchor, include_block, 1)

anchor = '''    calculateMemoryCacheSizes(cacheModel, cacheTotalCapacity, cacheMinDeadCapacity, cacheMaxDeadCapacity, deadDecodedDataDeletionInterval, backForwardCacheSize);
'''
replacement = anchor + '''
#if defined(__QNXNTO__)
    // BB10BROWSER_MEMORY_RESOURCE_CACHE_V1: cache-model=DocumentViewer keeps
    // NetworkCache/disk writes at zero, while this independent bounded RAM
    // cache preserves same-session CSS/JS/images and decoded resources.
    const char* bb10CacheValue = getenv("BB10_WPE_MEMORY_RESOURCE_CACHE_MB");
    char* bb10CacheEnd = nullptr;
    long bb10CacheMB = bb10CacheValue ? strtol(bb10CacheValue, &bb10CacheEnd, 10) : -1;
    if (!bb10CacheValue || bb10CacheEnd == bb10CacheValue || *bb10CacheEnd ||
        bb10CacheMB < -1 || bb10CacheMB > 128)
        bb10CacheMB = -1;
    if (bb10CacheMB >= 0) {
        cacheTotalCapacity = static_cast<unsigned>(bb10CacheMB) * 1024u * 1024u;
        cacheMinDeadCapacity = cacheTotalCapacity / 8u;
        cacheMaxDeadCapacity = cacheTotalCapacity / 4u;
    }
    fprintf(stderr, "[WEBKIT] bb10MemoryResourceCache requested_mb=%ld mode=%s effective_mb=%u disk_cache=unchanged back_forward=%u\\n",
        bb10CacheMB, bb10CacheMB < 0 ? "auto" : "exact",
        cacheTotalCapacity >> 20, backForwardCacheSize);
#endif
'''
if anchor not in text:
    raise SystemExit("WebProcess memory cache anchor not found")
text = text.replace(anchor, replacement, 1)
open(path, "w", encoding="utf-8").write(text)
print("Patched independent QNX memory resource cache capacity.")
PY
else
    echo "Memory resource cache patch already applied."
fi

if ! grep -q 'BB10BROWSER_IPC_TRACE_GATE_V1' "${ipc}"; then
python3 - "${ipc}" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = '''static void bb10IPCTrace(const char* format, ...)
{
    int fd = open("/accounts/1000/shared/misc/BB10browser/debug.log", O_WRONLY | O_CREAT | O_APPEND, 0666);
    if (fd < 0)
        return;

    char buffer[640];
    int offset = snprintf(buffer, sizeof(buffer), "[WEBKIT] bb10IPCTrace ");
    if (offset < 0 || offset >= static_cast<int>(sizeof(buffer))) {
        close(fd);
        return;
    }

    va_list args;
    va_start(args, format);
    int length = vsnprintf(buffer + offset, sizeof(buffer) - offset, format, args);
    va_end(args);
    if (length > 0) {
        size_t used = static_cast<size_t>(offset + length);
        if (used >= sizeof(buffer))
            used = sizeof(buffer) - 1;
        buffer[used++] = '\\n';
        write(fd, buffer, used);
    }
    close(fd);
}
'''
new = '''static void bb10IPCTrace(const char* format, ...)
{
    // BB10BROWSER_IPC_TRACE_GATE_V1: default-off and stderr-only. The former
    // implementation opened the shared flash debug.log for every startup IPC
    // line, defeating the child-log RAM routing and adding sync I/O noise.
    const char* enabled = getenv("BB10_WPE_IPC_TRACE");
    if (!enabled || enabled[0] != '1')
        return;

    char buffer[640];
    int offset = snprintf(buffer, sizeof(buffer), "[WEBKIT] bb10IPCTrace ");
    if (offset < 0 || offset >= static_cast<int>(sizeof(buffer)))
        return;

    va_list args;
    va_start(args, format);
    int length = vsnprintf(buffer + offset, sizeof(buffer) - offset, format, args);
    va_end(args);
    if (length > 0) {
        size_t used = static_cast<size_t>(offset + length);
        if (used >= sizeof(buffer))
            used = sizeof(buffer) - 1;
        buffer[used++] = '\\n';
        write(STDERR_FILENO, buffer, used);
    }
}
'''
if old not in text:
    raise SystemExit("bb10IPCTrace function anchor not found")
text = text.replace(old, new, 1)
open(path, "w", encoding="utf-8").write(text)
print("Patched IPC trace to opt-in RAM-routed stderr.")
PY
else
    echo "IPC trace gate already applied."
fi

grep -q 'BB10BROWSER_SOUP_RUNTIME_TUNING_V1' "${network}"
grep -q 'BB10BROWSER_MEMORY_RESOURCE_CACHE_V1' "${webprocess}"
grep -q 'BB10BROWSER_IPC_TRACE_GATE_V1' "${ipc}"
echo "WPE_RUNTIME_TUNING_PATCH_OK"
