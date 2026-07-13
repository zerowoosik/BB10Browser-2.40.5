#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
stable_runtime="${WPE_STABLE_SOUP3_RUNTIME:-/stable/.bb10-build/wpe-runtime/qnx-arm-wpe-soup3-opt}"
prefix="${WPE_BROTLI_AB_PREFIX:-/workspace/.bb10-build/wpe-deps-soup3-brotli-ab/qnx-arm}"
runtime="${WPE_BROTLI_AB_RUNTIME:-/workspace/.bb10-build/wpe-runtime/qnx-arm-wpe-soup3-brotli-ab}"
readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"

webkit="${runtime}/lib/libWPEWebKit-2.0.so.1"
soup="${runtime}/lib/libsoup-3.0.so.0"
brotli_dec="${runtime}/lib/libbrotlidec.so.1"
brotli_common="${runtime}/lib/libbrotlicommon.so.1"
nghttp2="${runtime}/lib/libnghttp2.so.38"

for path in "${readelf}" "${webkit}" "${soup}" "${brotli_dec}" "${brotli_common}" "${nghttp2}"; do
  [[ -f "${path}" ]] || { echo "missing Brotli A/B runtime artifact: ${path}" >&2; exit 20; }
done

webkit_dynamic="$("${readelf}" -d "${webkit}")"
soup_dynamic="$("${readelf}" -d "${soup}")"
brotli_dynamic="$("${readelf}" -d "${brotli_dec}")"

grep -q 'Shared library: \[libsoup-3.0.so.0\]' <<< "${webkit_dynamic}"
grep -q 'Shared library: \[libnghttp2.so.38\]' <<< "${soup_dynamic}"
grep -q 'Shared library: \[libbrotlidec.so.1\]' <<< "${soup_dynamic}"
grep -q 'Shared library: \[libbrotlicommon.so.1\]' <<< "${brotli_dynamic}"

prefix_soup_sha="$(sha256sum "${prefix}/lib/libsoup-3.0.so.0" | awk '{print $1}')"
runtime_soup_sha="$(sha256sum "${soup}" | awk '{print $1}')"
[[ "${prefix_soup_sha}" == "${runtime_soup_sha}" ]] || {
  echo "runtime libsoup is not the Brotli-enabled prefix build" >&2
  exit 30
}

stable_webkit_sha="$(sha256sum "${stable_runtime}/lib/libWPEWebKit-2.0.so.1" | awk '{print $1}')"
runtime_webkit_sha="$(sha256sum "${webkit}" | awk '{print $1}')"
[[ "${stable_webkit_sha}" == "${runtime_webkit_sha}" ]] || {
  echo "Brotli A/B runtime unexpectedly replaced the stable WebKit DSO" >&2
  exit 31
}

# Only the three A/B-produced DSOs are new. The rest of the runtime is copied
# byte-for-byte from the stable bundle (whose WebKit hash is checked below), so
# treating an inherited historical RPATH as a new Brotli failure is a false
# positive. New Soup/Brotli outputs must contain no volume path.
for elf in "${soup}" "${brotli_dec}" "${brotli_common}"; do
  if "${readelf}" -d "${elf}" 2>/dev/null | grep -E 'NEEDED|RPATH|RUNPATH' | grep -qE '/workspace|/stable'; then
    echo "absolute build-volume dynamic path remains in ${elf}" >&2
    exit 32
  fi
done

webkit_count="$(find "${runtime}/lib" -maxdepth 1 -type f -name 'libWPEWebKit*' | wc -l)"
[[ "${webkit_count}" -eq 1 ]] || {
  echo "expected one physical WebKit DSO, found ${webkit_count}" >&2
  exit 33
}

echo "SOUP3_BROTLI_DT_NEEDED_OK soup=libsoup-3.0.so.0 decoder=libbrotlidec.so.1 common=libbrotlicommon.so.1"
echo "SOUP3_BROTLI_RUNTIME_VERIFY_OK runtime=${runtime} soup_sha256=${runtime_soup_sha} webkit_sha256=${runtime_webkit_sha}"
