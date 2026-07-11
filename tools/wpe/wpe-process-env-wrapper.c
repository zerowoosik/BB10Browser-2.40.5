#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
/* QNX: <sys/resource.h> uses struct timeval but does not pull it in itself. */
#include <sys/time.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

static const char *base_name(const char *path)
{
    const char *slash = strrchr(path, '/');
    return slash ? slash + 1 : path;
}

static size_t dir_length(const char *path)
{
    const char *slash = strrchr(path, '/');
    return slash ? (size_t)(slash - path) : 1u;
}

static void copy_span(char *dst, size_t dst_size, const char *src, size_t len)
{
    if (len >= dst_size)
        len = dst_size - 1u;
    memcpy(dst, src, len);
    dst[len] = '\0';
}

static void set_env_value(const char *name, const char *value)
{
    if (setenv(name, value, 1) != 0)
        fprintf(stderr, "wpe-wrapper: setenv %s failed: %s\n", name, strerror(errno));
}

/* b67: default only - do NOT override what the app configured. The old
 * unconditional JSC_useJIT=false here silently defeated every JIT setting
 * since b56 (the web process ran pure interpreter while the app logged
 * baseline=1). Safe default stays false when nothing is inherited. */
static void set_env_default(const char *name, const char *value)
{
    if (setenv(name, value, 0) != 0)
        fprintf(stderr, "wpe-wrapper: setenv %s failed: %s\n", name, strerror(errno));
}

static int diagnostic_trace_enabled(void)
{
    const char *value = getenv("BB10_WPE_DIAGNOSTIC_TRACE");
    return value && value[0] == '1';
}

static void mkdir_if_needed(const char *path)
{
    if (mkdir(path, 0777) != 0 && errno != EEXIST)
        fprintf(stderr, "wpe-wrapper: mkdir %s failed: %s\n", path, strerror(errno));
}

static void write_fontconfig_file(const char *path, const char *cache_dir)
{
    FILE *file = fopen(path, "w");
    if (!file) {
        fprintf(stderr, "wpe-wrapper: fopen %s failed: %s\n", path, strerror(errno));
        return;
    }

    fprintf(file,
        "<?xml version=\"1.0\"?>\n"
        "<!DOCTYPE fontconfig SYSTEM \"fonts.dtd\">\n"
        "<fontconfig>\n"
        "  <dir>/usr/share/fonts</dir>\n"
        "  <dir>/base/usr/share/fonts</dir>\n"
        "  <dir>/base/usr/fonts</dir>\n"
        "  <dir>/accounts/1000/shared/fonts</dir>\n"
        "  <cachedir>%s</cachedir>\n"
        "</fontconfig>\n",
        cache_dir);
    fclose(file);
}

static void prepend_library_path(const char *native_dir)
{
    char lib_dir[1024];
    const char *old_value = getenv("LD_LIBRARY_PATH");

    snprintf(lib_dir, sizeof(lib_dir), "%s/lib", native_dir);
    if (old_value && old_value[0]) {
        char joined[2048];
        snprintf(joined, sizeof(joined), "%s:%s", lib_dir, old_value);
        set_env_value("LD_LIBRARY_PATH", joined);
    } else {
        set_env_value("LD_LIBRARY_PATH", lib_dir);
    }
}

static void prepend_preload(const char *native_dir)
{
    const char *old_value = getenv("LD_PRELOAD");

    (void)native_dir;
    if (old_value && old_value[0])
        set_env_value("LD_PRELOAD", old_value);
}

/* Read an env var as a limit in MB, falling back to fallback_mb when unset or
 * malformed. A value of 0 means "disable this limit" and is returned as-is.
 * Values <=0 (other than 0) or >4096 are rejected in favour of the fallback. */
static long limit_mb_from_env(const char *name, long fallback_mb)
{
    const char *value = getenv(name);
    char *end = NULL;
    long parsed;

    if (!value || !value[0])
        return fallback_mb;

    errno = 0;
    parsed = strtol(value, &end, 10);
    if (errno != 0 || end == value || (end && *end != '\0'))
        return fallback_mb;
    if (parsed == 0)
        return 0;
    if (parsed < 0 || parsed > 4096)
        return fallback_mb;
    return parsed;
}

/* Parse a permille (0.1% units, range 1..1000) env override for
 * RLIMIT_FREEMEM. 0 disables; malformed/out-of-range values fall back. */
static long limit_permille_from_env(const char *name, long fallback_permille)
{
    const char *value = getenv(name);
    char *end = NULL;
    long parsed;

    if (!value || !value[0])
        return fallback_permille;

    errno = 0;
    parsed = strtol(value, &end, 10);
    if (errno != 0 || end == value || (end && *end != '\0'))
        return fallback_permille;
    if (parsed == 0)
        return 0;
    if (parsed < 0 || parsed > 1000)
        return fallback_permille;
    return parsed;
}

/* Apply a single RLIMIT_* cap in MB. Normal success/disabled status is quiet;
 * only an actual failure belongs in the always-on child error log. */
static void apply_rlimit(int resource, const char *label, long mb)
{
    struct rlimit rl;
    int rc;

    if (mb <= 0)
        return;

    rl.rlim_cur = (rlim_t)((unsigned long)mb * 1024ul * 1024ul);
    rl.rlim_max = rl.rlim_cur;
    rc = setrlimit(resource, &rl);
    if (rc != 0)
        fprintf(stderr, "wpe-wrapper: rlimit %s=%ldMB failed errno=%d\n",
            label, mb, errno);
}

int main(int argc, char **argv)
{
    static const char suffix[] = "/libexec/wpe-webkit-1.0";
    const char *argv0 = (argc > 0 && argv[0] && argv[0][0]) ? argv[0] : "WPEWebProcess";
    const char *base = base_name(argv0);
    size_t dlen = dir_length(argv0);
    char dir[1024];
    char native_dir[1024];
    char target[1200];
    char icu_data_dir[1200];
    char gio_modules_dir[1200];
    char ca_cert_file[1200];
    char xdg_cache_home[1200];
    char fontconfig_cache_dir[1200];
    char fontconfig_file[1200];
    char dbus_session_address[1200];
    char dbus_system_address[1200];
    const char *home = getenv("HOME");
    char **child_argv;
    int i;

    copy_span(dir, sizeof(dir), argv0, dlen);

    if (strlen(dir) > strlen(suffix) &&
        strcmp(dir + strlen(dir) - strlen(suffix), suffix) == 0) {
        copy_span(native_dir, sizeof(native_dir), dir, strlen(dir) - strlen(suffix));
    } else {
        snprintf(native_dir, sizeof(native_dir), "%s/../..", dir);
    }

    prepend_library_path(native_dir);
    prepend_preload(native_dir);
    set_env_value("WEBKIT_EXEC_PATH", dir);
    set_env_value("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS", "1");
    set_env_default("JSC_useJIT", "false");
    set_env_default("JSC_useBaselineJIT", "false");
    set_env_default("JSC_useDFGJIT", "false");
    set_env_default("JSC_useFTLJIT", "false");
    set_env_default("JSC_useOMGJIT", "false");
    set_env_default("JSC_useRegExpJIT", "false");
    set_env_default("JSC_useConcurrentJIT", "false");
    set_env_default("JSC_useWebAssembly", "false");
    set_env_value("LANG", "en_US.UTF-8");
    set_env_value("LC_ALL", "en_US.UTF-8");
    set_env_value("LC_CTYPE", "en_US.UTF-8");
    set_env_value("CHARSET", "UTF-8");
    set_env_value("G_FILENAME_ENCODING", "UTF-8");
    snprintf(icu_data_dir, sizeof(icu_data_dir), "%s/lib", native_dir);
    snprintf(gio_modules_dir, sizeof(gio_modules_dir), "%s/lib/gio/modules", native_dir);
    snprintf(ca_cert_file, sizeof(ca_cert_file), "/accounts/1000/shared/misc/BB10browser/cacert.pem");
    snprintf(xdg_cache_home, sizeof(xdg_cache_home), "%s/data/cache", home && home[0] ? home : native_dir);
    snprintf(fontconfig_cache_dir, sizeof(fontconfig_cache_dir), "%s/fontconfig", xdg_cache_home);
    snprintf(fontconfig_file, sizeof(fontconfig_file), "%s/fonts.conf", xdg_cache_home);
    mkdir_if_needed(xdg_cache_home);
    mkdir_if_needed(fontconfig_cache_dir);
    write_fontconfig_file(fontconfig_file, fontconfig_cache_dir);
    set_env_value("ICU_DATA", icu_data_dir);
    set_env_value("GIO_USE_VFS", "local");
    set_env_value("GIO_USE_TLS", "gnutls");
    set_env_value("GIO_EXTRA_MODULES", gio_modules_dir);
    set_env_value("GIO_MODULE_DIR", gio_modules_dir);
    set_env_value("XDG_CACHE_HOME", xdg_cache_home);
    set_env_value("FONTCONFIG_CACHE_PATH", fontconfig_cache_dir);
    set_env_value("FONTCONFIG_FILE", fontconfig_file);
    set_env_value("FC_CACHEDIR", fontconfig_cache_dir);
    set_env_value("SSL_CERT_FILE", ca_cert_file);
    set_env_value("G_TLS_CA_FILE", ca_cert_file);
    set_env_value("GSETTINGS_BACKEND", "memory");
    snprintf(dbus_session_address, sizeof(dbus_session_address), "unix:path=%s/data/no-dbus-session", home && home[0] ? home : native_dir);
    snprintf(dbus_system_address, sizeof(dbus_system_address), "unix:path=%s/data/no-dbus-system", home && home[0] ? home : native_dir);
    set_env_value("DBUS_SESSION_BUS_ADDRESS", dbus_session_address);
    set_env_value("DBUS_SYSTEM_BUS_ADDRESS", dbus_system_address);

    snprintf(target, sizeof(target), "%s/%s.bin", dir, base);
    if (diagnostic_trace_enabled())
        fprintf(stderr,
        "wpe-wrapper: base=%s target=%s native=%s ld=%s preload=%s icu=%s cache=%s fontconfig_file=%s fontcache=%s jsc_jit=%s jsc_dfg=%s jsc_regexp=%s gio_tls=%s gio_modules=%s ssl_cert=%s dbus=%s lang=%s\n",
        base,
        target,
        native_dir,
        getenv("LD_LIBRARY_PATH") ? getenv("LD_LIBRARY_PATH") : "",
        getenv("LD_PRELOAD") ? getenv("LD_PRELOAD") : "",
        getenv("ICU_DATA") ? getenv("ICU_DATA") : "",
        getenv("XDG_CACHE_HOME") ? getenv("XDG_CACHE_HOME") : "",
        getenv("FONTCONFIG_FILE") ? getenv("FONTCONFIG_FILE") : "",
        getenv("FONTCONFIG_CACHE_PATH") ? getenv("FONTCONFIG_CACHE_PATH") : "",
        getenv("JSC_useJIT") ? getenv("JSC_useJIT") : "",
        getenv("JSC_useDFGJIT") ? getenv("JSC_useDFGJIT") : "",
        getenv("JSC_useRegExpJIT") ? getenv("JSC_useRegExpJIT") : "",
        getenv("GIO_USE_TLS") ? getenv("GIO_USE_TLS") : "",
        getenv("GIO_EXTRA_MODULES") ? getenv("GIO_EXTRA_MODULES") : "",
        getenv("SSL_CERT_FILE") ? getenv("SSL_CERT_FILE") : "",
        getenv("DBUS_SESSION_BUS_ADDRESS") ? getenv("DBUS_SESSION_BUS_ADDRESS") : "",
        getenv("LANG") ? getenv("LANG") : "");
    child_argv = calloc((size_t)argc + 1u, sizeof(char *));
    if (!child_argv) {
        fprintf(stderr, "wpe-wrapper: calloc failed\n");
        return 127;
    }

    child_argv[0] = target;
    for (i = 1; i < argc; ++i)
        child_argv[i] = argv[i];

    /* Cap the WebProcess address space/data segment so a runaway JS
     * memory-mapping burst fails with ENOMEM (and the process crashes)
     * long before it takes down the QNX kernel. The NetworkProcess shares
     * this wrapper but must not be capped, so gate on the target basename. */
    if (strcmp(base, "WPEWebProcess") == 0) {
#if defined(RLIMIT_AS)
        apply_rlimit(RLIMIT_AS, "AS",
            limit_mb_from_env("BB10_WPE_RLIMIT_AS_MB", 1024));
#elif defined(RLIMIT_VMEM)
        apply_rlimit(RLIMIT_VMEM, "AS",
            limit_mb_from_env("BB10_WPE_RLIMIT_AS_MB", 1024));
#else
        fprintf(stderr, "wpe-wrapper: rlimit AS unsupported on this platform\n");
#endif
#if defined(RLIMIT_DATA)
        apply_rlimit(RLIMIT_DATA, "DATA",
            limit_mb_from_env("BB10_WPE_RLIMIT_DATA_MB", 640));
#else
        fprintf(stderr, "wpe-wrapper: rlimit DATA unsupported on this platform\n");
#endif
#if defined(RLIMIT_FREEMEM)
        {
            long permille = limit_permille_from_env("BB10_WPE_RLIMIT_FREEMEM_PERMILLE", 350);
            if (permille > 0) {
                struct rlimit lim;
                lim.rlim_cur = (rlim_t)permille;
                lim.rlim_max = (rlim_t)permille;
                int rc = setrlimit(RLIMIT_FREEMEM, &lim);
                if (rc != 0)
                    fprintf(stderr, "wpe-wrapper: rlimit FREEMEM=%ld permille failed errno=%d\n",
                            permille, errno);
            }
        }
#endif
    }

    execv(target, child_argv);
    fprintf(stderr, "wpe-wrapper: execv %s failed: %s\n", target, strerror(errno));
    return 127;
}
