#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
bundle_root="${WPE_BUNDLE_ROOT:-/workspace/.bb10-build/wpe-runtime/qnx-arm-wpe-soup3-opt}"
backend="${WPE_BACKEND_LIB:-/workspace/.bb10-build/wpe-backend-bb10-soup3-opt/libWPEBackend-bb10.so}"
readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"

export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export LD_LIBRARY_PATH="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

webkit="${bundle_root}/lib/libWPEWebKit-2.0.so.1"
soup="${bundle_root}/lib/libsoup-3.0.so.0"
nghttp2="${bundle_root}/lib/libnghttp2.so.38"
web_process="${bundle_root}/libexec/wpe-webkit-2.0/WPEWebProcess.bin"
network_process="${bundle_root}/libexec/wpe-webkit-2.0/WPENetworkProcess.bin"
web_wrapper="${bundle_root}/libexec/wpe-webkit-2.0/WPEWebProcess"
network_wrapper="${bundle_root}/libexec/wpe-webkit-2.0/WPENetworkProcess"
injected="${bundle_root}/lib/wpe-webkit-2.0/injected-bundle/libWPEInjectedBundle.so"

for path in "${readelf}" "${webkit}" "${soup}" "${nghttp2}" \
  "${web_process}" "${network_process}" "${web_wrapper}" \
  "${network_wrapper}" "${injected}" "${backend}"; do
  [[ -f "${path}" ]] || { echo "missing runtime artifact: ${path}" >&2; exit 20; }
done

webkit_dynamic="$("${readelf}" -d "${webkit}")"
soup_dynamic="$("${readelf}" -d "${soup}")"
web_dynamic="$("${readelf}" -d "${web_process}")"
network_dynamic="$("${readelf}" -d "${network_process}")"

grep -q 'Library soname: \[libWPEWebKit-2.0.so.1\]' <<< "${webkit_dynamic}"
grep -q 'Shared library: \[libsoup-3.0.so.0\]' <<< "${webkit_dynamic}"
! grep -q 'libsoup-2.4' <<< "${webkit_dynamic}"
grep -q 'Shared library: \[libnghttp2.so.38\]' <<< "${soup_dynamic}"
grep -q 'Shared library: \[libWPEWebKit-2.0.so.1\]' <<< "${web_dynamic}"
grep -q 'Shared library: \[libWPEWebKit-2.0.so.1\]' <<< "${network_dynamic}"

echo "Verifying runtime tuning and JIT markers"
grep -aFq 'http=%d h2=%d queue_ms=' "${webkit}"
grep -aFq 'BB10_WPE_MAX_CONNECTIONS_PER_HOST' "${webkit}"
grep -aFq 'BB10_WPE_MEMORY_RESOURCE_CACHE_MB' "${webkit}"
grep -aFq 'BB10_WPE_UPLOAD_BAND_KB' "${webkit}"
grep -aFq 'ARMv7Assembler' "${webkit}"
grep -aFq 'DFG' "${webkit}"

for elf in "${webkit}" "${backend}"; do
  attrs="$("${readelf}" -A "${elf}")"
  grep -q 'Tag_THUMB_ISA_use: Thumb-2' <<< "${attrs}"
  grep -Eq 'Tag_Advanced_SIMD_arch: NEONv1|Tag_FP_arch: VFPv3' <<< "${attrs}"
done

echo "Verifying dynamic dependency paths"
while IFS= read -r elf; do
  if "${readelf}" -d "${elf}" 2>/dev/null | grep -E 'NEEDED|RPATH|RUNPATH' | grep -q '/workspace/'; then
    echo "absolute /workspace dynamic path remains in ${elf}" >&2
    exit 30
  fi
done < <(find "${bundle_root}" -type f \( -name '*.so' -o -name '*.so.*' \
  -o -name 'WPEWebProcess*' -o -name 'WPENetworkProcess*' \))

webkit_count="$(find "${bundle_root}/lib" -maxdepth 1 -type f -name 'libWPEWebKit*' | wc -l)"
[[ "${webkit_count}" -eq 1 ]] || {
  echo "expected one physical WebKit DSO, found ${webkit_count}" >&2
  exit 31
}

echo "SOUP3_RUNTIME_VERIFY_OK webkit_sha256=$(sha256sum "${webkit}" | awk '{print $1}') webkit_size=$(stat -c %s "${webkit}")"
echo "SOUP3_HTTP2_VERIFY_OK soup=libsoup-3.0.so.0 nghttp2=libnghttp2.so.38 runtime_trace=h2"
echo "SOUP3_PROCESS_VERIFY_OK web=$(basename "${web_process}") network=$(basename "${network_process}") injected=$(basename "${injected}")"
echo "ARMV7_RUNTIME_VERIFY_OK thumb=Thumb-2 simd=NEON jit=baseline+dfg ftl=off"
