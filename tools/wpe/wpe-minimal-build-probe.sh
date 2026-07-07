#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
build_dir="${WPE_BUILD_DIR:-/workspace/.bb10-build/wpe-gcc9/configure-wpe-2.40.5-minimal}"
icu_prefix="${WPE_ICU_PREFIX:-/workspace/.bb10-build/icu/qnx-arm-icu-66_1}"
wpe_deps_prefix="${WPE_DEPS_PREFIX:-/workspace/.bb10-build/wpe-deps/qnx-arm}"
jobs="${WPE_JOBS:-4}"

if [[ ! -d "${toolchain_root}" ]]; then
  echo "Missing GCC9 QNX toolchain root: ${toolchain_root}" >&2
  exit 20
fi

export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export QNX_CONFIGURATION="/work/tgxbb10-gcc9/bbndk"
export QNX_PREBUILT="${QNX_HOST}/arm-blackberry-qnx8eabi"
export QNX_PREBUILT_GCCLIB="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
export QNX_INC="${toolchain_root}/include"
export LD_LIBRARY_PATH="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

if [[ ! -f "${build_dir}/build.ninja" ]]; then
  echo "Missing WPE build.ninja: ${build_dir}/build.ninja" >&2
  echo "Run tools/wpe/Run-WPEConfigureProbe.ps1 first." >&2
  exit 30
fi

wpe_script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tools_dir="$(cd "${wpe_script_dir}/.." && pwd)"
jsc_patch_script="${tools_dir}/jsc/jsc-configure-probe.sh"

echo "Applying shared JSC/QNX source patches before WPE minimal build..."
JSC_PATCH_ONLY=1 \
BB10_GCC9_ROOT="${toolchain_root}" \
WEBKIT_SOURCE="${webkit_source}" \
JSC_BUILD_DIR="${build_dir}/patch-only" \
bash "${jsc_patch_script}"

gcc9_backport_script="${wpe_script_dir}/wpe-gcc9-cxx20-backport.sh"
if [[ -f "${gcc9_backport_script}" ]]; then
  echo "Applying GCC 9.3 C++20 backport (needed for WPE 2.42.x sources)..."
  WEBKIT_SOURCE="${webkit_source}" bash "${gcc9_backport_script}"
fi

qnx_stackbounds_script="${wpe_script_dir}/wpe-webkit-qnx-stackbounds-patch.sh"
if [[ -f "${qnx_stackbounds_script}" ]]; then
  echo "Applying real QNX StackBounds patch for WPE minimal build..."
  WEBKIT_SOURCE="${webkit_source}" bash "${qnx_stackbounds_script}"
fi

decoding_options_header="${webkit_source}/Source/WebCore/platform/graphics/DecodingOptions.h"
if [[ -f "${decoding_options_header}" ]] &&
    grep -q 'bool operator==(const DecodingOptions&) const = default;' "${decoding_options_header}"; then
  echo "Patching WebCore DecodingOptions equality for GCC 9.3..."
  python3 - "${decoding_options_header}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
old = "    bool operator==(const DecodingOptions&) const = default;"
new = """    bool operator==(const DecodingOptions& other) const
    {
        return m_decodingMode == other.m_decodingMode && m_sizeForDrawing == other.m_sizeForDrawing;
    }"""
if old not in text:
    raise SystemExit(f"expected DecodingOptions equality line not found in {path}")
path.write_text(text.replace(old, new, 1))
PY
fi

mapfile -t memmem_sources < <(
  grep -RIl --include='*.cpp' 'memmem(' "${webkit_source}/Source/WebCore" 2>/dev/null || true
)
for memmem_source in "${memmem_sources[@]}"; do
  if grep -q 'BB10BROWSER_QNX_MEMMEM_FALLBACK_V1' "${memmem_source}"; then
    continue
  fi

  echo "Patching WebCore memmem fallback for QNX: ${memmem_source#${webkit_source}/}"
  python3 - "${memmem_source}" <<'PY'
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
text = path.read_text()
marker = "namespace WebCore {\n"
suffix = re.sub(r"[^0-9A-Za-z_]", "_", path.stem)
function = f"bb10BrowserQnxMemmem_{suffix}"
fallback = """#if defined(__QNXNTO__)
#include <string.h>

static const void* {function}(const void* haystack, size_t haystackLength, const void* needle, size_t needleLength)
{{
    if (!needleLength)
        return haystack;
    if (!haystack || !needle || haystackLength < needleLength)
        return nullptr;

    const auto* haystackBytes = static_cast<const unsigned char*>(haystack);
    const auto* needleBytes = static_cast<const unsigned char*>(needle);
    const size_t lastOffset = haystackLength - needleLength;
    for (size_t offset = 0; offset <= lastOffset; ++offset) {{
        if (haystackBytes[offset] == needleBytes[0] && !::memcmp(haystackBytes + offset, needleBytes, needleLength))
            return haystackBytes + offset;
    }}
    return nullptr;
}}

#define memmem {function}
#endif
// BB10BROWSER_QNX_MEMMEM_FALLBACK_V1

""".format(function=function)
if marker not in text:
    raise SystemExit(f"expected namespace marker not found in {path}")
path.write_text(text.replace(marker, fallback + marker, 1))
PY
done

if ! command -v glib-compile-resources >/dev/null 2>&1 ||
    ! command -v glib-mkenums >/dev/null 2>&1; then
  if command -v apt-get >/dev/null 2>&1 && [[ "$(id -u)" == "0" ]]; then
    echo "Installing native GLib resource tools for WebKit generated sources..."
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y --no-install-recommends libglib2.0-bin libglib2.0-dev-bin
  fi
fi

for native_glib_tool in glib-compile-resources glib-mkenums; do
  if ! command -v "${native_glib_tool}" >/dev/null 2>&1; then
    echo "Missing native build-machine tool: ${native_glib_tool}" >&2
    exit 31
  fi
done

animation_effect="${webkit_source}/Source/WebCore/animation/AnimationEffect.cpp"
if [[ -f "${animation_effect}" ]]; then
  if grep -Eq 'fmod\([^,]+, [0-9]+\)' "${animation_effect}"; then
    echo "Patching AnimationEffect.cpp fmod() integer literal argument types for QNX GCC/libstdc++."
    perl -0pi.bak -e 's/\bfmod\(([^,\n]+), ([0-9]+)\)/fmod($1, $2.0)/g' "${animation_effect}"
  fi
fi

css_property_animation="${webkit_source}/Source/WebCore/animation/CSSPropertyAnimation.cpp"
if [[ -f "${css_property_animation}" ]]; then
  if grep -q 'remainder(std::max(fromLength, toLength), std::min(fromLength, toLength))' "${css_property_animation}"; then
    echo "Patching CSSPropertyAnimation.cpp remainder() argument types for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|remainder\(std::max\(fromLength, toLength\), std::min\(fromLength, toLength\)\)|std::remainder(static_cast<double>(std::max(fromLength, toLength)), static_cast<double>(std::min(fromLength, toLength)))|g' "${css_property_animation}"
  fi
fi

js_dom_convert_numbers="${webkit_source}/Source/WebCore/bindings/js/JSDOMConvertNumbers.cpp"
if [[ -f "${js_dom_convert_numbers}" ]]; then
  if grep -q 'x = fmod(x, LimitsTrait::numberOfValues);' "${js_dom_convert_numbers}"; then
    echo "Patching JSDOMConvertNumbers.cpp fmod() argument type for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|x = fmod\(x, LimitsTrait::numberOfValues\);|x = fmod(x, static_cast<double>(LimitsTrait::numberOfValues));|g' "${js_dom_convert_numbers}"
  fi
fi

timing_function="${webkit_source}/Source/WebCore/platform/animation/TimingFunction.cpp"
if [[ -f "${timing_function}" ]]; then
  if grep -q 'fmod(progress \* steps, 1)' "${timing_function}"; then
    echo "Patching TimingFunction.cpp fmod() integer literal argument type for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|fmod\(progress \* steps, 1\)|fmod(progress * steps, 1.0)|g' "${timing_function}"
  fi
fi

geometry_utilities="${webkit_source}/Source/WebCore/platform/graphics/GeometryUtilities.cpp"
if [[ -f "${geometry_utilities}" ]]; then
  if grep -q 'fmod(angle, 360)' "${geometry_utilities}"; then
    echo "Patching GeometryUtilities.cpp fmod() integer literal argument type for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|fmod\(angle, 360\)|fmod(angle, 360.0f)|g' "${geometry_utilities}"
  fi
fi

image_buffer_utilities_cairo="${webkit_source}/Source/WebCore/platform/graphics/cairo/ImageBufferUtilitiesCairo.cpp"
if [[ -f "${image_buffer_utilities_cairo}" ]] &&
    ! grep -q 'BB10BROWSER_QNX_CAIRO_PNG_GUARD_V1' "${image_buffer_utilities_cairo}"; then
  echo "Patching ImageBufferUtilitiesCairo.cpp for Cairo builds without PNG stream functions."
  python3 - "${image_buffer_utilities_cairo}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
old = """#if !PLATFORM(GTK)
static cairo_status_t writeFunction(void* output, const unsigned char* data, unsigned length)
{
    if (!reinterpret_cast<Vector<uint8_t>*>(output)->tryAppend(data, length))
        return CAIRO_STATUS_WRITE_ERROR;
    return CAIRO_STATUS_SUCCESS;
}

static bool encodeImage(cairo_surface_t* image, const String& mimeType, Vector<uint8_t>* output)
{
    ASSERT_UNUSED(mimeType, mimeType == \"image/png\"_s); // Only PNG output is supported for now.

    return cairo_surface_write_to_png_stream(image, writeFunction, output) == CAIRO_STATUS_SUCCESS;
}

Vector<uint8_t> encodeData(cairo_surface_t* image, const String& mimeType, std::optional<double>)
"""
new = """#if !PLATFORM(GTK)
#if CAIRO_HAS_PNG_FUNCTIONS
static cairo_status_t writeFunction(void* output, const unsigned char* data, unsigned length)
{
    if (!reinterpret_cast<Vector<uint8_t>*>(output)->tryAppend(data, length))
        return CAIRO_STATUS_WRITE_ERROR;
    return CAIRO_STATUS_SUCCESS;
}

static bool encodeImage(cairo_surface_t* image, const String& mimeType, Vector<uint8_t>* output)
{
    ASSERT_UNUSED(mimeType, mimeType == \"image/png\"_s); // Only PNG output is supported for now.

    return cairo_surface_write_to_png_stream(image, writeFunction, output) == CAIRO_STATUS_SUCCESS;
}
#else
static bool encodeImage(cairo_surface_t*, const String&, Vector<uint8_t>*)
{
    return false;
}
#endif
// BB10BROWSER_QNX_CAIRO_PNG_GUARD_V1

Vector<uint8_t> encodeData(cairo_surface_t* image, const String& mimeType, std::optional<double>)
"""
if old not in text:
    raise SystemExit(f"expected ImageBufferUtilitiesCairo non-GTK encode block not found in {path}")
path.write_text(text.replace(old, new, 1))
PY
fi

notification_service="${webkit_source}/Source/WebKit/UIProcess/Notifications/glib/NotificationService.cpp"
if [[ -f "${notification_service}" ]] &&
    ! grep -q 'BB10BROWSER_QNX_NOTIFICATION_CAIRO_PNG_GUARD_V1' "${notification_service}"; then
  echo "Patching NotificationService.cpp for Cairo builds without PNG stream functions."
  python3 - "${notification_service}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
old_file = """            auto status = cairo_surface_write_to_png_stream(surface.get(), [](void* userData, const unsigned char* data, unsigned length) -> cairo_status_t {
                int fd = *static_cast<int*>(userData);
                while (length) {
                    auto written = write(fd, data, length);
                    if (written == -1)
                        return CAIRO_STATUS_WRITE_ERROR;

                    length -= written;
                    data += written;
                }
                return CAIRO_STATUS_SUCCESS;
            }, &fd);

            close(fd);

            return status == CAIRO_STATUS_SUCCESS ? filename.get() : CString();
"""
new_file = """#if CAIRO_HAS_PNG_FUNCTIONS
            auto status = cairo_surface_write_to_png_stream(surface.get(), [](void* userData, const unsigned char* data, unsigned length) -> cairo_status_t {
                int fd = *static_cast<int*>(userData);
                while (length) {
                    auto written = write(fd, data, length);
                    if (written == -1)
                        return CAIRO_STATUS_WRITE_ERROR;

                    length -= written;
                    data += written;
                }
                return CAIRO_STATUS_SUCCESS;
            }, &fd);

            close(fd);

            return status == CAIRO_STATUS_SUCCESS ? filename.get() : CString();
#else
            close(fd);
            return { };
#endif
"""
old_buffer = """            GRefPtr<GByteArray> buffer = adoptGRef(g_byte_array_new());
            auto status = cairo_surface_write_to_png_stream(surface.get(), [](void* userData, const unsigned char* data, unsigned length) -> cairo_status_t {
                auto* buffer = static_cast<GByteArray*>(userData);
                g_byte_array_append(buffer, data, length);
                return CAIRO_STATUS_SUCCESS;
            }, buffer.get());

            if (status != CAIRO_STATUS_SUCCESS)
                return nullptr;

            return adoptGRef(g_byte_array_free_to_bytes(buffer.leakRef()));
"""
new_buffer = """#if CAIRO_HAS_PNG_FUNCTIONS
            GRefPtr<GByteArray> buffer = adoptGRef(g_byte_array_new());
            auto status = cairo_surface_write_to_png_stream(surface.get(), [](void* userData, const unsigned char* data, unsigned length) -> cairo_status_t {
                auto* buffer = static_cast<GByteArray*>(userData);
                g_byte_array_append(buffer, data, length);
                return CAIRO_STATUS_SUCCESS;
            }, buffer.get());

            if (status != CAIRO_STATUS_SUCCESS)
                return nullptr;

            return adoptGRef(g_byte_array_free_to_bytes(buffer.leakRef()));
#else
            return nullptr;
#endif
"""
if old_file not in text:
    raise SystemExit(f"expected NotificationService file PNG block not found in {path}")
if old_buffer not in text:
    raise SystemExit(f"expected NotificationService buffer PNG block not found in {path}")
text = text.replace(old_file, new_file, 1).replace(old_buffer, new_buffer, 1)
path.write_text(text + ("\n" if not text.endswith("\n") else "") + "// BB10BROWSER_QNX_NOTIFICATION_CAIRO_PNG_GUARD_V1\n")
PY
fi

web_automation_session_cairo="${webkit_source}/Source/WebKit/UIProcess/Automation/cairo/WebAutomationSessionCairo.cpp"
if [[ -f "${web_automation_session_cairo}" ]] &&
    ! grep -q 'BB10BROWSER_QNX_AUTOMATION_CAIRO_PNG_GUARD_V1' "${web_automation_session_cairo}"; then
  echo "Patching WebAutomationSessionCairo.cpp for Cairo builds without PNG stream functions."
  python3 - "${web_automation_session_cairo}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
old = """    Vector<unsigned char> pngData;
    cairo_surface_write_to_png_stream(surface, [](void* userData, const unsigned char* data, unsigned length) -> cairo_status_t {
        auto* pngData = static_cast<Vector<unsigned char>*>(userData);
        pngData->append(data, length);
        return CAIRO_STATUS_SUCCESS;
    }, &pngData);

    if (pngData.isEmpty())
        return std::nullopt;

    return base64EncodeToString(pngData);
"""
new = """#if CAIRO_HAS_PNG_FUNCTIONS
    Vector<unsigned char> pngData;
    cairo_surface_write_to_png_stream(surface, [](void* userData, const unsigned char* data, unsigned length) -> cairo_status_t {
        auto* pngData = static_cast<Vector<unsigned char>*>(userData);
        pngData->append(data, length);
        return CAIRO_STATUS_SUCCESS;
    }, &pngData);

    if (pngData.isEmpty())
        return std::nullopt;

    return base64EncodeToString(pngData);
#else
    return std::nullopt;
#endif
"""
if old not in text:
    raise SystemExit(f"expected WebAutomationSessionCairo PNG block not found in {path}")
path.write_text(text.replace(old, new, 1) + ("\n" if not text.endswith("\n") else "") + "// BB10BROWSER_QNX_AUTOMATION_CAIRO_PNG_GUARD_V1\n")
PY
fi

fe_morphology_software_applier="${webkit_source}/Source/WebCore/platform/graphics/filters/software/FEMorphologySoftwareApplier.cpp"
if [[ -f "${fe_morphology_software_applier}" ]]; then
  if grep -q 'sqrt(paintingData.radiusX \* paintingData.radiusY)' "${fe_morphology_software_applier}"; then
    echo "Patching FEMorphologySoftwareApplier.cpp sqrt() integer argument type for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|sqrt\(paintingData\.radiusX \* paintingData\.radiusY\)|sqrt(static_cast<double>(paintingData.radiusX) * static_cast<double>(paintingData.radiusY))|g' "${fe_morphology_software_applier}"
  fi
fi

transformation_matrix="${webkit_source}/Source/WebCore/platform/graphics/transforms/TransformationMatrix.cpp"
if [[ -f "${transformation_matrix}" ]]; then
  if grep -q 'copysign(largeNumber, outX)' "${transformation_matrix}" ||
      grep -q 'std::fmod(angle, 360)' "${transformation_matrix}"; then
    echo "Patching TransformationMatrix.cpp math overloads for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|copysign\(largeNumber, outX\)|copysign(static_cast<double>(largeNumber), outX)|g; s|copysign\(largeNumber, outY\)|copysign(static_cast<double>(largeNumber), outY)|g; s|std::fmod\(angle, 360\)|std::fmod(angle, 360.0)|g' "${transformation_matrix}"
  fi
fi

web_event_factory="${webkit_source}/Source/WebKit/Shared/libwpe/WebEventFactory.cpp"
if [[ -f "${web_event_factory}" ]]; then
  if grep -q 'std::copysign(1,' "${web_event_factory}"; then
    echo "Patching WebEventFactory.cpp copysign() argument types for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|std::copysign\(1, event2D->x_axis\)|std::copysign(1.0, event2D->x_axis)|g; s|std::copysign\(1, event2D->y_axis\)|std::copysign(1.0, event2D->y_axis)|g; s|std::copysign\(1, event->value\)|std::copysign(1.0, static_cast<double>(event->value))|g' "${web_event_factory}"
  fi
fi

wpe_view="${webkit_source}/Source/WebKit/UIProcess/API/wpe/WPEView.cpp"
if [[ -f "${wpe_view}" ]]; then
  if grep -q 'm_pageProxy.ptr()' "${wpe_view}"; then
    echo "Patching WPEView.cpp RefPtr trace pointer accessor for this WTF version."
    perl -0pi.bak -e 's|m_pageProxy\.ptr\(\)|m_pageProxy.get()|g' "${wpe_view}"
  fi
fi

webkit_web_page_glib="${webkit_source}/Source/WebKit/WebProcess/InjectedBundle/API/glib/WebKitWebPage.cpp"
if [[ -f "${webkit_web_page_glib}" ]] &&
    ! grep -q 'BB10BROWSER_QNX_FORM_SUBMISSION_STEP_GTYPE_V1' "${webkit_web_page_glib}"; then
  echo "Patching WebKitWebPage.cpp with FormSubmissionStep GType fallback."
  python3 - "${webkit_web_page_glib}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
anchor = '#include "WebKitWebProcessEnumTypes.h"\n'
fallback = """#include "WebKitWebProcessEnumTypes.h"

#ifndef WEBKIT_TYPE_FORM_SUBMISSION_STEP
static GType webkitFormSubmissionStepGetType()
{
    static gsize staticType;
    if (g_once_init_enter(&staticType)) {
        static const GEnumValue values[] = {
            { WEBKIT_FORM_SUBMISSION_WILL_SEND_DOM_EVENT, "WEBKIT_FORM_SUBMISSION_WILL_SEND_DOM_EVENT", "will-send-dom-event" },
            { WEBKIT_FORM_SUBMISSION_WILL_COMPLETE, "WEBKIT_FORM_SUBMISSION_WILL_COMPLETE", "will-complete" },
            { 0, nullptr, nullptr }
        };
        GType type = g_enum_register_static("WebKitFormSubmissionStep", values);
        g_once_init_leave(&staticType, type);
    }
    return staticType;
}
#define WEBKIT_TYPE_FORM_SUBMISSION_STEP (webkitFormSubmissionStepGetType())
#endif
// BB10BROWSER_QNX_FORM_SUBMISSION_STEP_GTYPE_V1
"""
if anchor not in text:
    raise SystemExit(f"expected WebKitWebPage enum types include not found in {path}")
path.write_text(text.replace(anchor, fallback, 1))
PY
fi

process_provider_libwpe="${webkit_source}/Source/WebKit/UIProcess/Launcher/libwpe/ProcessProviderLibWPE.cpp"
if [[ -f "${process_provider_libwpe}" ]] &&
    ! grep -q 'BB10BROWSER_QNX_DISABLE_LIBWPE_PROCESS_PROVIDER_V1' "${process_provider_libwpe}"; then
  echo "Patching ProcessProviderLibWPE.cpp to use GLib subprocess launcher on QNX."
  python3 - "${process_provider_libwpe}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()

include_anchor = '#include <wpe/wpe.h>\n'
include_replacement = """#include <wpe/wpe.h>
#if OS(QNX)
#include <stdio.h>
#endif
"""
if include_anchor not in text:
    raise SystemExit(f"expected wpe include not found in {path}")
text = text.replace(include_anchor, include_replacement, 1)

old = """bool ProcessProviderLibWPE::isEnabled()
{
    return m_provider.get();
}
"""
new = """bool ProcessProviderLibWPE::isEnabled()
{
#if OS(QNX)
    fprintf(stderr, "[WEBKIT] BB10 ProcessProviderLibWPE disabled on QNX; using GLib subprocess launcher\\n");
    return false;
#else
    return m_provider.get();
#endif
}

// BB10BROWSER_QNX_DISABLE_LIBWPE_PROCESS_PROVIDER_V1
"""
if old not in text:
    raise SystemExit(f"expected ProcessProviderLibWPE::isEnabled block not found in {path}")
path.write_text(text.replace(old, new, 1))
PY
fi

process_launcher_glib="${webkit_source}/Source/WebKit/UIProcess/Launcher/glib/ProcessLauncherGLib.cpp"
if [[ -f "${process_launcher_glib}" ]] &&
    ! grep -q 'BB10BROWSER_QNX_PROCESS_LAUNCHER_NO_ABORT_V1' "${process_launcher_glib}"; then
  echo "Patching ProcessLauncherGLib.cpp to log QNX child spawn failures without aborting the UI process."
  python3 - "${process_launcher_glib}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()

include_anchor = '#include <wtf/glib/GUniquePtr.h>\n'
include_replacement = """#include <wtf/glib/GUniquePtr.h>
#if OS(QNX)
#include <stdio.h>
#endif
"""
if include_anchor not in text:
    raise SystemExit(f"expected GUniquePtr include not found in {path}")
text = text.replace(include_anchor, include_replacement, 1)

old = """    if (!process.get())
        g_error("Unable to spawn a new child process: %s", error->message);

    const char* processIdStr = g_subprocess_get_identifier(process.get());
    if (!processIdStr)
        g_error("Spawned process died immediately. This should not happen.");
"""
new = """    if (!process.get()) {
#if OS(QNX)
        fprintf(stderr, "[WEBKIT] BB10 child process spawn failed: %s\\n", error ? error->message : "unknown");
        return;
#else
        g_error("Unable to spawn a new child process: %s", error->message);
#endif
    }

    const char* processIdStr = g_subprocess_get_identifier(process.get());
    if (!processIdStr) {
#if OS(QNX)
        fprintf(stderr, "[WEBKIT] BB10 child process died immediately after spawn\\n");
        return;
#else
        g_error("Spawned process died immediately. This should not happen.");
#endif
    }

// BB10BROWSER_QNX_PROCESS_LAUNCHER_NO_ABORT_V1
"""
if old not in text:
    raise SystemExit(f"expected ProcessLauncherGLib spawn failure block not found in {path}")
path.write_text(text.replace(old, new, 1))
PY
fi

platform_display_libwpe="${webkit_source}/Source/WebCore/platform/graphics/libwpe/PlatformDisplayLibWPE.cpp"
if [[ -f "${platform_display_libwpe}" ]]; then
  if grep -q 'getPlatformDisplay(eglPlatform, eglNativeDisplay, nullptr)' "${platform_display_libwpe}"; then
    echo "Patching PlatformDisplayLibWPE.cpp EGL native display cast for QNX."
    perl -0pi.bak -e 's|getPlatformDisplay\(eglPlatform, eglNativeDisplay, nullptr\)|getPlatformDisplay(eglPlatform, reinterpret_cast<void*>(eglNativeDisplay), nullptr)|g' "${platform_display_libwpe}"
  fi
fi

dns_header="${webkit_source}/Source/WebCore/platform/network/DNS.h"
if [[ -f "${dns_header}" ]] && ! grep -q 'BB10BROWSER_QNX_DNS_SOCKET_INCLUDE_V1' "${dns_header}"; then
  if grep -q '#include <netinet/in.h>' "${dns_header}"; then
    echo "Patching DNS.h to include sys/socket.h for QNX socket constants."
    perl -0pi.bak -e 's|#include <netinet/in.h>|#include <sys/socket.h>\n#include <netinet/in.h>|' "${dns_header}"
    printf '\n// BB10BROWSER_QNX_DNS_SOCKET_INCLUDE_V1\n' >> "${dns_header}"
  fi
fi

path_operation="${webkit_source}/Source/WebCore/rendering/PathOperation.cpp"
if [[ -f "${path_operation}" ]]; then
  if grep -q 'std::pow(std::max(distances.left(), distances.right()), 2)' "${path_operation}" ||
      grep -q 'std::pow(std::min(distances.left(), distances.right()), 2)' "${path_operation}"; then
    echo "Patching PathOperation.cpp pow() integer literal argument types for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|std::pow\(std::max\(distances\.left\(\), distances\.right\(\)\), 2\)|std::pow(std::max(distances.left(), distances.right()), 2.0)|g; s|std::pow\(std::max\(distances\.top\(\), distances\.bottom\(\)\), 2\)|std::pow(std::max(distances.top(), distances.bottom()), 2.0)|g; s|std::pow\(std::min\(distances\.left\(\), distances\.right\(\)\), 2\)|std::pow(std::min(distances.left(), distances.right()), 2.0)|g; s|std::pow\(std::min\(distances\.top\(\), distances\.bottom\(\)\), 2\)|std::pow(std::min(distances.top(), distances.bottom()), 2.0)|g' "${path_operation}"
  fi
fi

raster_shape="${webkit_source}/Source/WebCore/rendering/shapes/RasterShape.cpp"
if [[ -f "${raster_shape}" ]]; then
  if grep -q 'sqrt(2)' "${raster_shape}"; then
    echo "Patching RasterShape.cpp sqrt() integer literal argument type for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|sqrt\(2\)|sqrt(2.0)|g' "${raster_shape}"
  fi
fi

svg_parser_utilities="${webkit_source}/Source/WebCore/svg/SVGParserUtilities.cpp"
if [[ -f "${svg_parser_utilities}" ]]; then
  if grep -q 'pow(10.0, expsign \* static_cast<int>(exponent))' "${svg_parser_utilities}"; then
    echo "Patching SVGParserUtilities.cpp pow() exponent type for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|pow\(10\.0, expsign \* static_cast<int>\(exponent\)\)|pow(10.0, static_cast<double>(expsign * static_cast<int>(exponent)))|g' "${svg_parser_utilities}"
  fi
fi

file_system_storage_handle="${webkit_source}/Source/WebKit/NetworkProcess/storage/FileSystemStorageHandle.cpp"
if [[ -f "${file_system_storage_handle}" ]]; then
  if grep -q 'std::log2(newCapacity)' "${file_system_storage_handle}"; then
    echo "Patching FileSystemStorageHandle.cpp log2() argument type for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|std::log2\(newCapacity\)|std::log2(static_cast<double>(newCapacity))|g' "${file_system_storage_handle}"
  fi
  if grep -q 'pow(2, (int)std::log2' "${file_system_storage_handle}"; then
    echo "Patching FileSystemStorageHandle.cpp pow() argument types for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|pow\(2, \(int\)std::log2\(static_cast<double>\(newCapacity\)\) \+ 1\)|pow(2.0, static_cast<double>((int)std::log2(static_cast<double>(newCapacity)) + 1))|g; s|pow\(2, \(int\)std::log2\(newCapacity\) \+ 1\)|pow(2.0, static_cast<double>((int)std::log2(static_cast<double>(newCapacity)) + 1))|g' "${file_system_storage_handle}"
  fi
fi

page_color_sampler="${webkit_source}/Source/WebCore/page/PageColorSampler.cpp"
if [[ -f "${page_color_sampler}" ]]; then
  if grep -q 'pow(resolvedRightHandSide.lightness - resolvedLeftHandSide.lightness, 2)' "${page_color_sampler}"; then
    echo "Patching PageColorSampler.cpp pow() integer literal argument types for QNX GCC/libstdc++."
    python3 - "${page_color_sampler}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
old = "    return sqrt(pow(resolvedRightHandSide.lightness - resolvedLeftHandSide.lightness, 2) + pow(resolvedRightHandSide.a - resolvedLeftHandSide.a, 2) + pow(resolvedRightHandSide.b - resolvedLeftHandSide.b, 2));"
new = """    auto squareComponent = [](float value) -> double {
        return static_cast<double>(value) * static_cast<double>(value);
    };
    return sqrt(squareComponent(resolvedRightHandSide.lightness - resolvedLeftHandSide.lightness) + squareComponent(resolvedRightHandSide.a - resolvedLeftHandSide.a) + squareComponent(resolvedRightHandSide.b - resolvedLeftHandSide.b));"""
if old not in text:
    raise SystemExit(f"expected PageColorSampler colorDifference pow line not found in {path}")
path.write_text(text.replace(old, new, 1) + ("\n" if not text.endswith("\n") else "") + "// BB10BROWSER_QNX_PAGE_COLOR_SAMPLER_POW_V1\n")
PY
  fi
fi

scrolling_momentum_calculator="${webkit_source}/Source/WebCore/platform/ScrollingMomentumCalculator.cpp"
if [[ -f "${scrolling_momentum_calculator}" ]]; then
  if grep -q 'std::pow(m_snapAnimationDecayFactor,' "${scrolling_momentum_calculator}"; then
    echo "Patching ScrollingMomentumCalculator.cpp pow() base type for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|std::pow\(m_snapAnimationDecayFactor,|std::pow(static_cast<double>(m_snapAnimationDecayFactor),|g' "${scrolling_momentum_calculator}"
  fi
  if grep -q 'std::pow(progress, i)' "${scrolling_momentum_calculator}"; then
    echo "Patching ScrollingMomentumCalculator.cpp cubic progress pow() types for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|std::pow\(progress, i\)|static_cast<float>(std::pow(static_cast<double>(progress), static_cast<double>(i)))|g' "${scrolling_momentum_calculator}"
  fi
fi

mixed_content_checker="${webkit_source}/Source/WebCore/loader/MixedContentChecker.cpp"
if [[ -f "${mixed_content_checker}" ]] && ! grep -q 'BB10BROWSER_QNX_MIXED_CONTENT_FRAMELOADER_INCLUDE_V1' "${mixed_content_checker}"; then
  echo "Patching MixedContentChecker.cpp to include FrameLoader.h explicitly."
  python3 - "${mixed_content_checker}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
anchor = '#include "Frame.h"\n'
addition = '#include "FrameLoader.h"\n'
marker = '// BB10BROWSER_QNX_MIXED_CONTENT_FRAMELOADER_INCLUDE_V1\n'
if addition not in text:
    if anchor not in text:
        raise SystemExit(f"BACKPORT ANCHOR FAILURE: MixedContentChecker Frame.h include not found in {path}")
    text = text.replace(anchor, anchor + addition, 1)
path.write_text(text + ("\n" if not text.endswith("\n") else "") + marker)
PY
fi

if [[ -f "${mixed_content_checker}" ]] && ! grep -q 'BB10BROWSER_QNX_MIXED_CONTENT_FRAMELOADERCLIENT_INCLUDE_V1' "${mixed_content_checker}"; then
  echo "Patching MixedContentChecker.cpp to include FrameLoaderClient.h explicitly."
  python3 - "${mixed_content_checker}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
anchor = '#include "FrameLoader.h"\n'
fallback_anchor = '#include "Frame.h"\n'
addition = '#include "FrameLoaderClient.h"\n'
marker = '// BB10BROWSER_QNX_MIXED_CONTENT_FRAMELOADERCLIENT_INCLUDE_V1\n'
if addition not in text:
    if anchor in text:
        text = text.replace(anchor, anchor + addition, 1)
    elif fallback_anchor in text:
        text = text.replace(fallback_anchor, fallback_anchor + addition, 1)
    else:
        raise SystemExit(f"BACKPORT ANCHOR FAILURE: MixedContentChecker loader include anchor not found in {path}")
path.write_text(text + ("\n" if not text.endswith("\n") else "") + marker)
PY
fi

color_transfer_functions="${webkit_source}/Source/WebCore/platform/graphics/ColorTransferFunctions.h"
if [[ -f "${color_transfer_functions}" ]]; then
  if grep -q 'return std::pow(c, 1.0 / gamma) \* sign;' "${color_transfer_functions}"; then
    echo "Patching ColorTransferFunctions.h pow() argument type for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|return std::pow\(c, 1\.0 / gamma\) \* sign;|return static_cast<T>(std::pow(static_cast<double>(c), 1.0 / gamma) * sign);|g' "${color_transfer_functions}"
  fi
  if grep -q 'clampTo<T>(std::pow(c, 1.0 / gamma), 0, 1)' "${color_transfer_functions}"; then
    echo "Patching ColorTransferFunctions.h clampTo pow() argument type for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|clampTo<T>\(std::pow\(c, 1\.0 / gamma\), 0, 1\)|clampTo<T>(std::pow(static_cast<double>(c), 1.0 / gamma), 0, 1)|g' "${color_transfer_functions}"
  fi
fi

color_normalization="${webkit_source}/Source/WebCore/platform/graphics/ColorNormalization.h"
if [[ -f "${color_normalization}" ]]; then
  if grep -q 'std::fmod(std::fmod(hue, 360.0) + 360.0, 360.0)' "${color_normalization}"; then
    echo "Patching ColorNormalization.h fmod() hue type for QNX GCC/libstdc++."
    perl -0pi.bak -e 's|std::fmod\(std::fmod\(hue, 360\.0\) \+ 360\.0, 360\.0\)|std::fmod(std::fmod(static_cast<double>(hue), 360.0) + 360.0, 360.0)|g' "${color_normalization}"
  fi
fi

cd "${build_dir}"

if [[ -f build.ninja ]] && ! grep -q 'BB10BROWSER_WPE_LINK_DEPS_V1' build.ninja; then
  echo "Patching build.ninja with QNX dependency rpath-link/link libraries."
  WPE_DEPS_PREFIX_FOR_NINJA="${wpe_deps_prefix}" \
  WPE_ICU_PREFIX_FOR_NINJA="${icu_prefix}" \
  QNX_TARGET_FOR_NINJA="${QNX_TARGET}" \
  python3 - build.ninja <<'PY'
from pathlib import Path
import os
import sys

path = Path(sys.argv[1])
deps = os.environ["WPE_DEPS_PREFIX_FOR_NINJA"]
icu = os.environ["WPE_ICU_PREFIX_FOR_NINJA"]
qnx_target = os.environ["QNX_TARGET_FOR_NINJA"]
extra_flags = (
    f" -L{deps}/lib -L{icu}/lib"
    f" -Wl,-rpath-link,{deps}/lib"
    f" -Wl,-rpath-link,{icu}/lib"
    f" -Wl,-rpath-link,{qnx_target}/usr/lib"
)
extra_libs = (
    f" {deps}/lib/libintl.so.8"
    f" {deps}/lib/libgmodule-2.0.so.0.7400.7"
    f" {deps}/lib/libffi.so.9"
    f" {deps}/lib/libpcre2-8.so"
)

lines = []
for line in path.read_text().splitlines():
    if line.startswith("  LINK_FLAGS =") and "-Wl,-rpath-link," not in line:
        line += extra_flags
    elif line.startswith("  LINK_LIBRARIES =") and "libpcre2-8.so" not in line:
        line += extra_libs
    lines.append(line)

lines.append("# BB10BROWSER_WPE_LINK_DEPS_V1")
path.write_text("\n".join(lines) + "\n")
PY
fi

if [[ -f build.ninja ]] && ! grep -q 'BB10BROWSER_QNX_LOWLEVEL_INTERPRETER_O0_V1' build.ninja; then
  echo "Patching LowLevelInterpreter.cpp compile flags to avoid GCC 9.3 compile-time stall."
  python3 - build.ninja <<'PY'
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
target_fragment = "Source/JavaScriptCore/CMakeFiles/LowLevelInterpreterLib.dir/llint/LowLevelInterpreter.cpp.o"
lines = path.read_text().splitlines()
patched = 0
in_target = False
out = []

for line in lines:
    if line.startswith("build "):
        in_target = target_fragment in line
    if in_target and line.startswith("  FLAGS ="):
        updated = re.sub(r"(?<!\\S)-O[123](?!\\S)", "-O0", line)
        if "-DRELEASE_WITHOUT_OPTIMIZATIONS" not in updated:
            updated += " -DRELEASE_WITHOUT_OPTIMIZATIONS"
        if updated != line:
            patched += 1
            line = updated
    out.append(line)

if not patched:
    raise SystemExit(f"BACKPORT ANCHOR FAILURE: LowLevelInterpreter.cpp optimization flag not found in {path}")

out.append("# BB10BROWSER_QNX_LOWLEVEL_INTERPRETER_O0_V1")
path.write_text("\n".join(out) + "\n")
PY
fi

if [[ -f build.ninja ]] && ! grep -q 'BB10BROWSER_QNX_LOWLEVEL_INTERPRETER_RELEASE_GUARD_V1' build.ninja; then
  echo "Patching LowLevelInterpreter.cpp release guard define for -O0 compile."
  python3 - build.ninja <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
target_fragment = "Source/JavaScriptCore/CMakeFiles/LowLevelInterpreterLib.dir/llint/LowLevelInterpreter.cpp.o"
lines = path.read_text().splitlines()
patched = 0
in_target = False
out = []

for line in lines:
    if line.startswith("build "):
        in_target = target_fragment in line
    if in_target and line.startswith("  FLAGS =") and "-DRELEASE_WITHOUT_OPTIMIZATIONS" not in line:
        line += " -DRELEASE_WITHOUT_OPTIMIZATIONS"
        patched += 1
    out.append(line)

if not patched and not any(target_fragment in line for line in lines):
    raise SystemExit(f"BACKPORT ANCHOR FAILURE: LowLevelInterpreter.cpp target not found in {path}")

out.append("# BB10BROWSER_QNX_LOWLEVEL_INTERPRETER_RELEASE_GUARD_V1")
path.write_text("\n".join(out) + "\n")
PY
fi

echo "WPE minimal build probe"
echo "Build dir: ${build_dir}"
echo "Jobs: ${jobs}"
arm-blackberry-qnx8eabi-g++ --version | head -n 1
ninja --version

target_list="${build_dir}/ninja-targets-all.txt"
interesting_targets="${build_dir}/ninja-targets-interesting.txt"
ninja -t targets all > "${target_list}"
grep -aE '(bmalloc|WTF|PAL|JavaScriptCore|WebCore|WebKit|MiniBrowser)' "${target_list}" > "${interesting_targets}" || true

echo "Interesting Ninja targets:"
sed -n '1,220p' "${interesting_targets}"

target_exists() {
  local target="$1"
  if grep -qE "(^|/)${target}:" "${target_list}"; then
    return 0
  fi

  if ninja -n "${target}" >/tmp/wpe-ninja-dry-run.log 2>&1; then
    return 0
  fi

  return 1
}

build_target() {
  local target="$1"
  if ! target_exists "${target}"; then
    echo "Skipping missing Ninja target: ${target}"
    return 2
  fi

  echo
  echo "Building Ninja target: ${target}"
  # Keep going after failures (-k 0) so a single build pass surfaces every
  # GCC9 operator!= / comparison error at once instead of one per rebuild.
  # Harmless for a clean build: ninja still exits non-zero if anything failed,
  # so WPE_MINIMAL_BUILD_OK only prints on full success.
  ninja -k 0 -j "${jobs}" "${target}"
}

build_first_available() {
  local target
  for target in "$@"; do
    if target_exists "${target}"; then
      build_target "${target}"
      return 0
    fi
  done

  echo "None of these Ninja targets are available: $*" >&2
  return 1
}

build_optional_target() {
  local target="$1"
  if target_exists "${target}"; then
    build_target "${target}"
  else
    echo "Skipping missing Ninja target: ${target}"
  fi
}

build_optional_target WTF
build_optional_target bmalloc
build_optional_target JavaScriptCore
build_optional_target PAL
build_target WebCore
build_first_available WebKit WPEWebKit WebKit2

echo
echo "Relevant WPE build outputs:"
find "${build_dir}" \
  \( -name 'libWPEWebKit*.so*' \
  -o -name 'libWebKit*.so*' \
  -o -name 'libJavaScriptCore*.so*' \
  -o -name 'libWebCore*.a' \
  -o -name 'libWTF*.a' \
  -o -name 'libbmalloc*.a' \) \
  -print | sort

echo "WPE_MINIMAL_BUILD_OK"
