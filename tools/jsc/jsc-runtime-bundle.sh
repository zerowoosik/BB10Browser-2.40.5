#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
build_dir="${JSC_BUILD_DIR:-/workspace/.bb10-build/jsc-gcc9/configure-wpe-2.40.5}"
icu_prefix="${JSC_ICU_PREFIX:-/workspace/.bb10-build/icu/qnx-arm-icu-66_1}"
bundle_root="${JSC_BUNDLE_ROOT:-/workspace/.bb10-build/jsc-runtime/qnx-arm-jsc-smoke}"

export PATH="${toolchain_root}/bin:${PATH}"
export LD_LIBRARY_PATH="${toolchain_root}/x86_64-linux/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"

jsc_bin="${build_dir}/bin/jsc"
jsc_lib="${build_dir}/lib/libJavaScriptCore.so.1.0.0"

for path in "${jsc_bin}" "${jsc_lib}" "${icu_prefix}/lib/libicuuc.so.66" "${icu_prefix}/lib/libicui18n.so.66" "${icu_prefix}/lib/libicudata.so.66"; do
  if [[ ! -e "${path}" ]]; then
    echo "Missing required runtime input: ${path}" >&2
    exit 20
  fi
done

find_runtime_lib() {
  local name="$1"
  local found

  found="$(find "${toolchain_root}" -type f -name "${name}" | head -n 1 || true)"
  if [[ -z "${found}" ]]; then
    echo "Could not find GCC runtime library: ${name}" >&2
    exit 30
  fi

  printf '%s\n' "${found}"
}

copy_file() {
  local src="$1"
  local dst="$2"

  cp -L "${src}" "${dst}"
  chmod 0644 "${dst}"
}

rm -rf "${bundle_root}"
mkdir -p "${bundle_root}/bin" "${bundle_root}/lib" "${bundle_root}/smoke"

cp -L "${jsc_bin}" "${bundle_root}/bin/jsc"
chmod 0755 "${bundle_root}/bin/jsc"

copy_file "${jsc_lib}" "${bundle_root}/lib/libJavaScriptCore.so.1.0.0"
copy_file "${jsc_lib}" "${bundle_root}/lib/libJavaScriptCore.so.1"
copy_file "${jsc_lib}" "${bundle_root}/lib/libJavaScriptCore.so"

for name in libicuuc libicui18n libicudata; do
  copy_file "${icu_prefix}/lib/${name}.so.66" "${bundle_root}/lib/${name}.so.66"
  copy_file "${icu_prefix}/lib/${name}.so.66" "${bundle_root}/lib/${name}.so"
done

copy_file "$(find_runtime_lib libstdc++.so.6)" "${bundle_root}/lib/libstdc++.so.6"
copy_file "$(find_runtime_lib libgcc_s.so.1)" "${bundle_root}/lib/libgcc_s.so.1"

cat > "${bundle_root}/smoke/es_smoke.js" <<'EOF'
const values = [1, 2, 3].flatMap((x) => [x, x ** 2]);
const maybe = ({ webkit: { port: "JSC" } }).webkit?.port ?? "missing";
const big = 40n + 2n;

class Gate {
  #value = 42;
  value() {
    return this.#value;
  }
}

if (values.join(",") !== "1,1,2,4,3,9")
  throw new Error("array/exp smoke failed");
if (maybe !== "JSC")
  throw new Error("optional chaining smoke failed");
if (big !== 42n)
  throw new Error("bigint smoke failed");
if (new Gate().value() !== 42)
  throw new Error("private field smoke failed");

print("JSC_SMOKE_OK values=" + values.length + " bigint=" + big.toString());
EOF

cat > "${bundle_root}/run-jsc-smoke.sh" <<'EOF'
#!/bin/sh
set -eu

root_dir=$(CDPATH= cd "$(dirname "$0")" && pwd)

export LD_LIBRARY_PATH="$root_dir/lib:${LD_LIBRARY_PATH:-}"
exec "$root_dir/bin/jsc" "$root_dir/smoke/es_smoke.js"
EOF
chmod 0755 "${bundle_root}/run-jsc-smoke.sh"

cat > "${bundle_root}/README.txt" <<'EOF'
BB10Browser JavaScriptCore smoke bundle.

Run on BB10/QNX:

  cd <this directory>
  ./run-jsc-smoke.sh

Expected output starts with:

  JSC_SMOKE_OK
EOF

{
  echo "Bundle: ${bundle_root}"
  echo "Created: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "Files:"
  find "${bundle_root}" -type f | sort | sed "s#^${bundle_root}/##"
  echo
  echo "SHA256:"
  (cd "${bundle_root}" && find . -type f | sort | xargs sha256sum)
} > "${bundle_root}/manifest.txt"

{
  echo "jsc:"
  arm-blackberry-qnx8eabi-readelf -d "${bundle_root}/bin/jsc" | grep -E 'NEEDED|RPATH|RUNPATH' || true
  echo
  echo "libJavaScriptCore:"
  arm-blackberry-qnx8eabi-readelf -d "${bundle_root}/lib/libJavaScriptCore.so.1" | grep -E 'NEEDED|RPATH|RUNPATH' || true
} > "${bundle_root}/deps.txt"

tar_path="${bundle_root}.tar.gz"
tar -C "$(dirname "${bundle_root}")" -czf "${tar_path}" "$(basename "${bundle_root}")"

echo "JSC runtime bundle OK:"
echo "${bundle_root}"
echo "${tar_path}"
find "${bundle_root}" -maxdepth 2 -type f | sort
