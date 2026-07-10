#!/usr/bin/env bash
# BB10BROWSER_CHILD_LOG_DIR_V1: child stdio logs go where the app says.
#
# b77 killed the APP-side sync-logging storm, yet the next idle death was the
# same vm_pageio@301 kernel trap in devb-sdmmc address space with
# WPEWebProcess as the running thread: the child processes' stdout/stderr
# files (texGL instrumentation, backend traces, console messages) still land
# on flash through the same buggy page-I/O path. Route them via
# BB10_WPE_CHILD_LOG_DIR instead; the app defaults it to /dev/shmem (RAM,
# flat namespace - no subdirectory in the pattern). Unset env keeps the old
# $HOME/logs behavior.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
launcher="${webkit_source}/Source/WebKit/UIProcess/Launcher/glib/ProcessLauncherGLib.cpp"

[[ -f "${launcher}" ]] || { echo "missing source: ${launcher}" >&2; exit 1; }

if grep -q 'BB10BROWSER_CHILD_LOG_DIR_V1' "${launcher}"; then
  echo "Child-log-dir patch already applied."
  echo "CHILDLOG_PATCH_OK"
  exit 0
fi

python3 - "${launcher}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

anchor = '''    snprintf(bb10ChildStdoutPath, sizeof(bb10ChildStdoutPath), "%s/logs/wpe-child-%d-%s.stdout.log",
        bb10HomeDir, static_cast<int>(m_launchOptions.processType), processIdentifier.get());
    snprintf(bb10ChildStderrPath, sizeof(bb10ChildStderrPath), "%s/logs/wpe-child-%d-%s.stderr.log",
        bb10HomeDir, static_cast<int>(m_launchOptions.processType), processIdentifier.get());'''
if anchor not in text:
    raise SystemExit("child stdio path anchor not found")
replacement = '''    // BB10BROWSER_CHILD_LOG_DIR_V1: flash-backed child logs kept feeding the
    // devb-sdmmc vm_pageio kernel bug (idle deaths with WPEWebProcess as the
    // running thread). The app points this at /dev/shmem (RAM, flat names).
    const char* bb10ChildLogDir = g_getenv("BB10_WPE_CHILD_LOG_DIR");
    if (bb10ChildLogDir && bb10ChildLogDir[0]) {
        snprintf(bb10ChildStdoutPath, sizeof(bb10ChildStdoutPath), "%s/wpe-child-%d-%s.stdout.log",
            bb10ChildLogDir, static_cast<int>(m_launchOptions.processType), processIdentifier.get());
        snprintf(bb10ChildStderrPath, sizeof(bb10ChildStderrPath), "%s/wpe-child-%d-%s.stderr.log",
            bb10ChildLogDir, static_cast<int>(m_launchOptions.processType), processIdentifier.get());
    } else {
        snprintf(bb10ChildStdoutPath, sizeof(bb10ChildStdoutPath), "%s/logs/wpe-child-%d-%s.stdout.log",
            bb10HomeDir, static_cast<int>(m_launchOptions.processType), processIdentifier.get());
        snprintf(bb10ChildStderrPath, sizeof(bb10ChildStderrPath), "%s/logs/wpe-child-%d-%s.stderr.log",
            bb10HomeDir, static_cast<int>(m_launchOptions.processType), processIdentifier.get());
    }'''
text = text.replace(anchor, replacement, 1)

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Child log dir env routing installed.")
PY

echo "CHILDLOG_PATCH_OK"
