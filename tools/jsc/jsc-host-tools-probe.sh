#!/usr/bin/env bash
set -euo pipefail

echo "== OS =="
if [[ -f /etc/os-release ]]; then
  cat /etc/os-release
else
  uname -a
fi

echo "== Package managers =="
for tool in apt-get apk yum dnf zypper; do
  if command -v "${tool}" >/dev/null 2>&1; then
    echo "${tool}: $(command -v "${tool}")"
  else
    echo "${tool}: missing"
  fi
done

echo "== Build tools =="
for tool in cmake ninja make gcc g++ python3 python pip3 pip perl ruby bison flex gperf pkg-config git curl wget xz tar; do
  if command -v "${tool}" >/dev/null 2>&1; then
    path="$(command -v "${tool}")"
    version="$("${tool}" --version 2>/dev/null | head -n 1 || true)"
    echo "${tool}: ${path} ${version}"
  else
    echo "${tool}: missing"
  fi
done
