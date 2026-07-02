#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
build_dir="${JSC_BUILD_DIR:-/workspace/.bb10-build/jsc-gcc9/configure-wpe-2.40.5}"

if [[ ! -d "${toolchain_root}" ]]; then
  echo "Missing GCC9 QNX toolchain root: ${toolchain_root}" >&2
  exit 20
fi

if [[ ! -f "${build_dir}/build.ninja" ]]; then
  echo "Missing Ninja build file in ${build_dir}" >&2
  exit 30
fi

export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export QNX_CONFIGURATION="/work/tgxbb10-gcc9/bbndk"
export QNX_PREBUILT="${QNX_HOST}/arm-blackberry-qnx8eabi"
export QNX_PREBUILT_GCCLIB="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
export QNX_INC="${toolchain_root}/include"
export LD_LIBRARY_PATH="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

if ! command -v python3 >/dev/null 2>&1; then
  echo "python3 is required for compile_commands probing." >&2
  exit 40
fi

compdb="/tmp/bb10-jsc-compdb.json"
ninja -C "${build_dir}" -t compdb > "${compdb}"

probe_cpp="/tmp/bb10-icu-visibility.cpp"
cat > "${probe_cpp}" <<'PROBE'
#include "config.h"

#if !defined(U_SHOW_INTERNAL_API)
#define U_SHOW_INTERNAL_API 1
#endif
#include <unicode/utypes.h>
#if defined(U_HIDE_INTERNAL_API)
#undef U_HIDE_INTERNAL_API
#endif
#include <unicode/udat.h>
#include <unicode/udatpg.h>
#include <unicode/ufieldpositer.h>

#if UCONFIG_NO_FORMATTING
#error UCONFIG_NO_FORMATTING_IS_ONE
#endif

static UDateTimePGDisplayWidth bb10Width = UDATPG_WIDE;
static UDateFormatStyle bb10Style = UDAT_PATTERN;
using BB10DateFormatForFields = decltype(&udat_formatForFields);
using BB10FieldDisplayName = decltype(&udatpg_getFieldDisplayName);
PROBE

python3 - "${compdb}" "${probe_cpp}" <<'PY'
import json
import os
import shlex
import subprocess
import sys

compdb_path = sys.argv[1]
probe_cpp = sys.argv[2]

with open(compdb_path, "r", encoding="utf-8") as handle:
    commands = json.load(handle)

entry = None
for candidate in commands:
    if candidate.get("file", "").endswith("/Source/JavaScriptCore/runtime/IntlDateTimeFormat.cpp"):
        entry = candidate
        break

if entry is None:
    raise SystemExit("Could not find IntlDateTimeFormat.cpp in Ninja compdb")

if "arguments" in entry:
    original = list(entry["arguments"])
else:
    original = shlex.split(entry["command"])

source_file = entry["file"]
clean = []
skip_next = False
for arg in original:
    if skip_next:
        skip_next = False
        continue
    if arg in {"-c", "-o", "-MF", "-MT", "-MQ"}:
        skip_next = True
        continue
    if arg in {"-MD", "-MMD"}:
        continue
    if arg == source_file or arg.endswith("/IntlDateTimeFormat.cpp"):
        continue
    if arg.startswith("-fdiagnostics-color"):
        continue
    clean.append(arg)

def run_probe(label, command, stdout_path=None):
    print(f"== {label} ==")
    print(" ".join(shlex.quote(part) for part in command))
    stdout = subprocess.PIPE
    if stdout_path:
        stdout = open(stdout_path, "w", encoding="utf-8")
    try:
        result = subprocess.run(command, stdout=stdout, stderr=subprocess.PIPE, text=True)
    finally:
        if stdout_path:
            stdout.close()
    if result.stdout and not stdout_path:
        print(result.stdout[-4000:])
    if result.stderr:
        relevant = []
        for line in result.stderr.splitlines():
            if (
                "unicode/" in line
                or "config.h" in line
                or "error:" in line
                or "UCONFIG" in line
                or "UDateTimePGDisplayWidth" in line
                or "UDAT_PATTERN" in line
                or "udat_formatForFields" in line
            ):
                relevant.append(line)
        if relevant:
            print("\n".join(relevant[-120:]))
        else:
            print(result.stderr[-4000:])
    print(f"{label} rc={result.returncode}")
    return result.returncode

syntax_rc = run_probe("scratch ICU syntax", clean + ["-fsyntax-only", probe_cpp])

scratch_i = "/tmp/bb10-icu-visibility.i"
run_probe("scratch ICU include trace", clean + ["-E", "-H", probe_cpp], scratch_i)

with open(scratch_i, "r", encoding="utf-8", errors="ignore") as handle:
    scratch_preprocessed = handle.read()
print("scratch has UDateTimePGDisplayWidth:", "UDateTimePGDisplayWidth" in scratch_preprocessed)
print("scratch has UDAT_PATTERN:", "UDAT_PATTERN" in scratch_preprocessed)
print("scratch has udat_formatForFields:", "udat_formatForFields" in scratch_preprocessed)

real_i = "/tmp/bb10-intl-datetime.i"
run_probe("IntlDateTimeFormat include trace", clean + ["-E", "-H", source_file], real_i)

with open(real_i, "r", encoding="utf-8", errors="ignore") as handle:
    real_preprocessed = handle.read()
print("real has UDateTimePGDisplayWidth:", "UDateTimePGDisplayWidth" in real_preprocessed)
print("real has UDAT_PATTERN:", "UDAT_PATTERN" in real_preprocessed)
print("real has udat_formatForFields:", "udat_formatForFields" in real_preprocessed)

real_syntax_rc = run_probe("IntlDateTimeFormat syntax", clean + ["-fsyntax-only", source_file])
if syntax_rc or real_syntax_rc:
    raise SystemExit(1)
PY
