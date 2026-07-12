#!/usr/bin/env bash
# Guard the b112 Soup3 construct-only connection fix.  This intentionally
# patches the volume source before asking Ninja for a dry-run, then restores
# the source if the existing graph wants anything broader than one WebCore
# unified C++ object plus archive/DSO relinks.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
build_dir="${WPE_BUILD_DIR:-/workspace/.bb10-build/wpe-gcc9/configure-wpe-2.40.5-soup3-opt}"
source_file="${webkit_source}/Source/WebCore/platform/network/soup/SoupNetworkSession.cpp"
patch_script="${BB10_TOOLS_ROOT:-/workspace/tools}/wpe/wpe-webkit-qnx-runtime-tuning-patch.sh"
backup_file="${source_file}.b112-preflight-backup"
dry_run="$(mktemp)"

cleanup() {
    rm -f "${dry_run}"
}
trap cleanup EXIT

[[ -f "${source_file}" ]] || { echo "PREFLIGHT_ABORT missing_source=${source_file}" >&2; exit 20; }
[[ -f "${build_dir}/build.ninja" ]] || { echo "PREFLIGHT_ABORT missing_graph=${build_dir}/build.ninja" >&2; exit 21; }
[[ -f "${patch_script}" ]] || { echo "PREFLIGHT_ABORT missing_patch=${patch_script}" >&2; exit 22; }

cp -p "${source_file}" "${backup_file}"
restore_source() {
    cp -p "${backup_file}" "${source_file}"
    rm -f "${backup_file}"
}

WEBKIT_SOURCE="${webkit_source}" bash "${patch_script}"

set +e
ninja -C "${build_dir}" -n WebKit >"${dry_run}" 2>&1
dry_rc=$?
set -e
cat "${dry_run}"
if [[ "${dry_rc}" -ne 0 ]]; then
    restore_source
    echo "PREFLIGHT_ABORT ninja_rc=${dry_rc} source_restored=1" >&2
    exit 30
fi

cxx_count="$(grep -c 'Building CXX object' "${dry_run}" || true)"
c_count="$(grep -c 'Building C object' "${dry_run}" || true)"
action_count="$(grep -c '^\[[0-9][0-9]*/[0-9][0-9]*\]' "${dry_run}" || true)"
if grep -q 'Re-running CMake' "${dry_run}" ||
        [[ "${cxx_count}" -gt 1 ]] || [[ "${c_count}" -gt 0 ]] ||
        [[ "${action_count}" -gt 12 ]]; then
    restore_source
    echo "PREFLIGHT_ABORT cxx=${cxx_count} c=${c_count} actions=${action_count} source_restored=1" >&2
    exit 31
fi

if ! grep -q 'BB10BROWSER_SOUP3_CONSTRUCT_LIMITS_V3' "${source_file}"; then
    restore_source
    echo "PREFLIGHT_ABORT v3_marker_missing=1 source_restored=1" >&2
    exit 32
fi

rm -f "${backup_file}"
echo "SOUP3_CONNECTION_INCREMENTAL_OK cxx=${cxx_count} c=${c_count} actions=${action_count} source_restored=0"
