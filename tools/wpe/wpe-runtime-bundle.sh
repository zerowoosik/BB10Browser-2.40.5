#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
build_dir="${WPE_BUILD_DIR:-/workspace/.bb10-build/wpe-gcc9/configure-wpe-2.40.5-minimal}"
deps_prefix="${WPE_DEPS_PREFIX:-/workspace/.bb10-build/wpe-deps/qnx-arm}"
icu_prefix="${WPE_ICU_PREFIX:-/workspace/.bb10-build/icu/qnx-arm-icu-66_1}"
bundle_root="${WPE_BUNDLE_ROOT:-/workspace/.bb10-build/wpe-runtime/qnx-arm-wpe-smoke}"
wpe_api_version="${WPE_API_VERSION:-1.0}"

case "${wpe_api_version}" in
  1.0)
    webkit_soname="libWPEWebKit-1.0.so.3"
    webkit_full_name="libWPEWebKit-1.0.so.3.20.7"
    support_dir="wpe-webkit-1.0"
    soup_soname="libsoup-2.4.so.1"
    ;;
  2.0)
    webkit_soname="libWPEWebKit-2.0.so.1"
    webkit_full_name="libWPEWebKit-2.0.so.1.0.7"
    support_dir="wpe-webkit-2.0"
    soup_soname="libsoup-3.0.so.0"
    ;;
  *)
    echo "Unsupported WPE_API_VERSION=${wpe_api_version}; expected 1.0 or 2.0" >&2
    exit 19
    ;;
esac

readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"
cc="${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"
main_lib="${build_dir}/lib/${webkit_full_name}"
web_process="${build_dir}/bin/WPEWebProcess"
network_process="${build_dir}/bin/WPENetworkProcess"
injected_bundle="${build_dir}/lib/libWPEInjectedBundle.so"
inspector_resources="${build_dir}/lib/libWPEWebInspectorResources.so"
icu_data_name="icudt66l.dat"

export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_CONFIGURATION="/work/tgxbb10-gcc9/bbndk"
export QNX_PREBUILT="${QNX_HOST}/arm-blackberry-qnx8eabi"
export QNX_PREBUILT_GCCLIB="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
export QNX_INC="${toolchain_root}/include"
export LD_LIBRARY_PATH="${toolchain_root}/x86_64-linux/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

search_dirs=(
  "${build_dir}/lib"
  "${deps_prefix}/lib"
  "${icu_prefix}/lib"
  "${toolchain_root}/x86_64-linux/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
  "${toolchain_root}/arm-blackberry-qnx8eabi/usr/lib"
  "${toolchain_root}/arm-blackberry-qnx8eabi/lib"
)

system_libs=(
  "libc.so.3"
  "libm.so.2"
  "libsocket.so.3"
)

for path in "${readelf}" "${main_lib}" "${deps_prefix}/lib/libwpe-1.0.so.1" "${deps_prefix}/lib/${soup_soname}"; do
  if [[ ! -e "${path}" ]]; then
    echo "Missing required WPE runtime input: ${path}" >&2
    exit 20
  fi
done

is_system_lib() {
  local name="$1"
  local lib

  for lib in "${system_libs[@]}"; do
    if [[ "${name}" == "${lib}" ]]; then
      return 0
    fi
  done

  return 1
}

find_lib() {
  local name="$1"
  local dir
  local found

  for dir in "${search_dirs[@]}"; do
    if [[ -e "${dir}/${name}" ]]; then
      printf '%s\n' "${dir}/${name}"
      return 0
    fi
  done

  for dir in "${search_dirs[@]}"; do
    found="$(find "${dir}" -maxdepth 1 \( -type f -o -type l \) -name "${name}*" | sort | head -n 1 || true)"
    if [[ -n "${found}" ]]; then
      printf '%s\n' "${found}"
      return 0
    fi
  done

  return 1
}

needed_names() {
  local lib="$1"

  "${readelf}" -d "${lib}" \
    | sed -n 's/.*Shared library: \[\(.*\)\].*/\1/p'
}

copy_runtime_lib() {
  local src="$1"
  local runtime_name="$2"
  local dst="${bundle_root}/lib/${runtime_name}"

  cp -L "${src}" "${dst}"
  chmod 0644 "${dst}"
}

clear_runtime_paths() {
  local lib="$1"
  local path

  while IFS= read -r path; do
    [[ -z "${path}" ]] && continue
    DYNAMIC_PATH="${path}" perl -0pi -e '
      my $path = $ENV{"DYNAMIC_PATH"} . "\0";
      my $empty = "\0" x length($path);
      s/\Q$path\E/$empty/g;
    ' "${lib}"
  done < <("${readelf}" -d "${lib}" 2>/dev/null \
    | sed -n 's/.*Library rpath: \[\(.*\)\].*/\1/p; s/.*Library runpath: \[\(.*\)\].*/\1/p')
}

clear_absolute_needed_paths() {
  local elf="$1"
  local path
  local name

  while IFS= read -r path; do
    [[ -z "${path}" ]] && continue
    [[ "${path}" = /* ]] || continue
    name="$(basename "${path}")"
    DYNAMIC_PATH="${path}" DYNAMIC_NAME="${name}" perl -0pi -e '
      my $old = $ENV{"DYNAMIC_PATH"} . "\0";
      my $new = $ENV{"DYNAMIC_NAME"} . "\0";
      next if length($new) > length($old);
      $new .= "\0" x (length($old) - length($new));
      s/\Q$old\E/$new/g;
    ' "${elf}"
  done < <("${readelf}" -d "${elf}" 2>/dev/null \
    | sed -n 's/.*Shared library: \[\(\/.*\)\].*/\1/p')
}

patch_string_literal() {
  local file="$1"
  local old="$2"
  local new="$3"

  if (( ${#new} > ${#old} )); then
    echo "Replacement is longer than original: ${old} -> ${new}" >&2
    exit 41
  fi

  STRING_OLD="${old}" STRING_NEW="${new}" perl -0pi -e '
    my $old = $ENV{"STRING_OLD"} . "\0";
    my $new = $ENV{"STRING_NEW"} . "\0";
    die "replacement is longer\n" if length($new) > length($old);
    $new .= "\0" x (length($old) - length($new));
    s/\Q$old\E/$new/g;
  ' "${file}"
}

patch_webkit_runtime_paths() {
  local file="$1"

  # BB10's root filesystem is read-only, so the default /usr/local WPE
  # install paths cannot be created as symlinks during device smoke tests.
  # Keep the replacement strings shorter so the ELF can be patched in-place.
  patch_string_literal "${file}" "/usr/local/libexec/${support_dir}" "data/${support_dir}"
  patch_string_literal "${file}" "/usr/local/lib/${support_dir}/injected-bundle/" "data/wpe-lib/injected-bundle/"
  patch_string_literal "${file}" "/usr/local/lib/${support_dir}" "data/wpe-lib"
}

patch_bb10_runtime_library_names() {
  local epoxy="${bundle_root}/lib/libepoxy.so.0"

  if [[ -e "${epoxy}" ]]; then
    # BB10 exposes GLESv2 as libGLESv2.so.1. libepoxy's Linux-oriented
    # runtime loader probes .so.2, which forced us to package a mismatched
    # alias. Keep the same string length and use the system GLES/EGL pair.
    patch_string_literal "${epoxy}" "libGLESv2.so.2" "libGLESv2.so.1"
  fi
}

copy_icu_data_file() {
  local candidate
  local candidates=(
    "${icu_prefix}/share/icu/66.1/${icu_data_name}"
    "/workspace/.bb10-build/icu/icu/source/data/in/${icu_data_name}"
    "/workspace/.bb10-build/icu/build-host-66_1/data/out/tmp/${icu_data_name}"
  )

  for candidate in "${candidates[@]}"; do
    if [[ -e "${candidate}" ]]; then
      cp -L "${candidate}" "${bundle_root}/lib/${icu_data_name}"
      chmod 0644 "${bundle_root}/lib/${icu_data_name}"
      echo "Copied ICU data: ${candidate}"
      return 0
    fi
  done

  echo "Missing ICU data file ${icu_data_name}; break iterators may crash at runtime" >&2
  return 1
}

copy_ca_cert_file() {
  local candidate
  local candidates=(
    "${WPE_CA_BUNDLE:-}"
    "/etc/ssl/certs/ca-certificates.crt"
    "/usr/share/ca-certificates/mozilla/GlobalSign_Root_CA.crt"
  )

  for candidate in "${candidates[@]}"; do
    [[ -n "${candidate}" ]] || continue
    if [[ -e "${candidate}" ]]; then
      cp -L "${candidate}" "${bundle_root}/lib/cacert.pem"
      chmod 0644 "${bundle_root}/lib/cacert.pem"
      echo "Copied CA bundle: ${candidate}"
      return 0
    fi
  done

  echo "Missing CA bundle; HTTPS may only work with TLS errors ignored" >&2
  return 1
}

copy_gio_tls_modules() {
  local module
  local module_dir="${bundle_root}/lib/gio/modules"

  [[ "${#gio_module_sources[@]}" -gt 0 ]] || return 0

  mkdir -p "${module_dir}"
  for module in "${gio_module_sources[@]}"; do
    cp -L "${module}" "${module_dir}/$(basename "${module}")"
    chmod 0644 "${module_dir}/$(basename "${module}")"
    echo "Copied GIO module: ${module}"
  done
}

compile_wpe_process_wrapper() {
  local src="${bundle_root}/libexec/${support_dir}/wpe-process-env-wrapper.c"
  local out="${bundle_root}/libexec/${support_dir}/WPEWebProcess"

  cat > "${src}" <<'EOF'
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
    static const char suffix[] = "/libexec/@WPE_SUPPORT_DIR@";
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
            limit_mb_from_env("BB10_WPE_RLIMIT_AS_MB", 1536));
#elif defined(RLIMIT_VMEM)
        apply_rlimit(RLIMIT_VMEM, "AS",
            limit_mb_from_env("BB10_WPE_RLIMIT_AS_MB", 1536));
#else
        fprintf(stderr, "wpe-wrapper: rlimit AS unsupported on this platform\n");
#endif
#if defined(RLIMIT_DATA)
        apply_rlimit(RLIMIT_DATA, "DATA",
            limit_mb_from_env("BB10_WPE_RLIMIT_DATA_MB", 768));
#else
        fprintf(stderr, "wpe-wrapper: rlimit DATA unsupported on this platform\n");
#endif
#if defined(RLIMIT_FREEMEM)
        {
            long permille = limit_permille_from_env("BB10_WPE_RLIMIT_FREEMEM_PERMILLE", 850);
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
EOF

  sed -i "s/@WPE_SUPPORT_DIR@/${support_dir}/g" "${src}"

  "${cc}" --sysroot="${QNX_TARGET}" -std=gnu11 -Wall -Wextra -O2 \
    "${src}" -o "${out}"
  cp "${out}" "${bundle_root}/libexec/${support_dir}/WPENetworkProcess"
  chmod 0755 "${out}" "${bundle_root}/libexec/${support_dir}/WPENetworkProcess"
  rm -f "${src}"
}

rm -rf "${bundle_root}"
mkdir -p "${bundle_root}/lib"

declare -A processed
queue_names=("${webkit_soname}")
queue_sources=("${main_lib}")
gio_module_sources=()

if [[ -d "${deps_prefix}/lib/gio/modules" ]]; then
  while IFS= read -r module; do
    gio_module_sources+=("${module}")
    while IFS= read -r dep; do
      [[ -z "${dep}" ]] && continue
      if [[ "${dep}" = /* ]]; then
        dep="$(basename "${dep}")"
      fi
      queue_names+=("${dep}")
      queue_sources+=("")
    done < <(needed_names "${module}")
  done < <(find "${deps_prefix}/lib/gio/modules" -maxdepth 1 -type f -name '*gnutls*.so' | sort)
fi

while [[ "${#queue_names[@]}" -gt 0 ]]; do
  name="${queue_names[0]}"
  src="${queue_sources[0]}"
  queue_names=("${queue_names[@]:1}")
  queue_sources=("${queue_sources[@]:1}")

  if is_system_lib "${name}"; then
    continue
  fi

  if [[ -n "${processed[${name}]:-}" ]]; then
    continue
  fi

  if [[ -z "${src}" ]]; then
    if ! src="$(find_lib "${name}")"; then
      echo "Could not find runtime dependency: ${name}" >&2
      exit 30
    fi
  fi

  copy_runtime_lib "${src}" "${name}"
  processed["${name}"]="${src}"

  while IFS= read -r dep; do
    [[ -z "${dep}" ]] && continue
    if [[ "${dep}" = /* ]]; then
      dep="$(basename "${dep}")"
    fi
    queue_names+=("${dep}")
    queue_sources+=("")
  done < <(needed_names "${src}")
done

# Runtime consumers and the DSO SONAME use .so.3. Keep exactly that one
# physical file in the BAR: duplicate regular files defeat the prefault page
# cache and triple the installed WebKit footprint. Avoid symlinks because the
# Windows staging and BB10 BAR paths do not preserve them reliably.
patch_webkit_runtime_paths "${bundle_root}/lib/${webkit_soname}"
if [[ ! -f "${bundle_root}/lib/${webkit_soname}" ]]; then
  echo "Canonical WebKit runtime DSO missing from bundle" >&2
  exit 31
fi
echo "BB10_WPE_SINGLE_WEBKIT_DSO_OK name=${webkit_soname}"
patch_bb10_runtime_library_names
copy_icu_data_file
copy_ca_cert_file || true
copy_gio_tls_modules

if [[ -e "${web_process}" && -e "${network_process}" ]]; then
  mkdir -p "${bundle_root}/libexec/${support_dir}"
  cp -L "${web_process}" "${bundle_root}/libexec/${support_dir}/WPEWebProcess.bin"
  cp -L "${network_process}" "${bundle_root}/libexec/${support_dir}/WPENetworkProcess.bin"
  chmod 0755 "${bundle_root}/libexec/${support_dir}/WPEWebProcess.bin" \
    "${bundle_root}/libexec/${support_dir}/WPENetworkProcess.bin"
  compile_wpe_process_wrapper
else
  echo "WPE process executables not found; bundle will remain loader-smoke only" >&2
fi

if [[ -e "${injected_bundle}" ]]; then
  mkdir -p "${bundle_root}/lib/${support_dir}/injected-bundle"
  cp -L "${injected_bundle}" "${bundle_root}/lib/${support_dir}/injected-bundle/libWPEInjectedBundle.so"
  chmod 0644 "${bundle_root}/lib/${support_dir}/injected-bundle/libWPEInjectedBundle.so"
fi

if [[ -e "${inspector_resources}" ]]; then
  mkdir -p "${bundle_root}/lib/${support_dir}"
  cp -L "${inspector_resources}" "${bundle_root}/lib/${support_dir}/libWPEWebInspectorResources.so"
  chmod 0644 "${bundle_root}/lib/${support_dir}/libWPEWebInspectorResources.so"
fi

while IFS= read -r elf; do
  clear_runtime_paths "${elf}"
  clear_absolute_needed_paths "${elf}"
done < <(find "${bundle_root}" -type f \( -name '*.so' -o -name '*.so.*' -o -name 'WPEWebProcess' -o -name 'WPENetworkProcess' -o -name 'WPEWebProcess.bin' -o -name 'WPENetworkProcess.bin' \))

for lib in "${bundle_root}/lib"/*.so*; do
  clear_runtime_paths "${lib}"
done

cat > "${bundle_root}/README.txt" <<EOF
BB10Browser WPE WebKit loader-smoke runtime bundle.

This bundle is for Gate 3C+ WPE runtime smoke:

  dlopen("${webkit_soname}", RTLD_NOW | RTLD_GLOBAL)
  optional WPEWebProcess / WPENetworkProcess launch tests

It does not prove local HTML rendering by itself. Rendering still needs the
BB10 Screen/BPS/libscreen WPE backend or WPEPlatform adapter.
EOF

{
  echo "Bundle: ${bundle_root}"
  echo "Created: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "Runtime files:"
  find "${bundle_root}/lib" -maxdepth 1 -type f -printf '%f\n' | sort
  echo
  echo "WebKit support files:"
  find "${bundle_root}" -type f \( -path '*/libexec/*' -o -path "*/${support_dir}/*" \) -printf '%P\n' | sort
  echo
  echo "NEEDED closure:"
  for lib in "${bundle_root}/lib"/*.so*; do
    echo "## $(basename "${lib}")"
    "${readelf}" -d "${lib}" | grep -E 'NEEDED|RPATH|RUNPATH|SONAME' || true
  done
} > "${bundle_root}/manifest.txt"

# Skip the manifest's own header line ("Bundle: /workspace/...") — only
# dependency entries (NEEDED/RPATH/RUNPATH/SONAME) may not reference the
# container tree.
if grep '/workspace/' "${bundle_root}/manifest.txt" | grep -v '^Bundle:' | grep -q .; then
  grep '/workspace/' "${bundle_root}/manifest.txt" | grep -v '^Bundle:' >&2
  echo "Bundle still contains an absolute /workspace dependency" >&2
  exit 40
fi

echo "WPE runtime bundle OK:"
echo "${bundle_root}"
find "${bundle_root}/lib" -maxdepth 1 -type f -printf '%f\n' | sort
find "${bundle_root}" -type f \( -path '*/libexec/*' -o -path "*/${support_dir}/*" \) -printf '%P\n' | sort
