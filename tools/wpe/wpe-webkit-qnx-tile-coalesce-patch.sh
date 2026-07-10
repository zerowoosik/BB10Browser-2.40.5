#!/usr/bin/env bash
# BB10BROWSER_TILE_COALESCE_V1: remove only superseded queued tile updates.
#
# CoordinatedBackingStore normally appends every update for a tile and uploads
# all of them at the next commit. On BB10/Adreno 225 that turns progressive
# painting into repeated glTexSubImage2D uploads and repeated 1MB safety
# drains. When a newer update fully covers an older destination rectangle for
# the same tile geometry, the older upload cannot affect the final texture and
# is safe to discard. Partial/non-overlapping updates are always preserved.
#
# Runtime gate: BB10_WPE_COALESCE_TILE_UPDATES=1 (default is off in main.c so
# one BAR can run a baseline and a coalescing A/B test).
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
store="${webkit_source}/Source/WebCore/platform/graphics/texmap/coordinated/CoordinatedBackingStore.cpp"

[[ -f "${store}" ]] || { echo "missing source: ${store}" >&2; exit 1; }

if grep -q 'BB10BROWSER_TILE_COALESCE_V1' "${store}"; then
  echo "Tile-coalesce patch already applied."
  echo "TILE_COALESCE_PATCH_OK"
  exit 0
fi

python3 - "${store}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

include_anchor = '#include "TextureMapperGL.h"\n'
if include_anchor not in text:
    raise SystemExit('include anchor not found')
text = text.replace(include_anchor, include_anchor + '''
#include <cstdio> // BB10BROWSER_TILE_COALESCE_V1
#include <cstdlib>
#include <cstring>
''', 1)

function_anchor = '''namespace WebCore {

void CoordinatedBackingStoreTile::addUpdate(Update&& update)
{
    m_updates.append(WTFMove(update));
}
'''
if function_anchor not in text:
    raise SystemExit('addUpdate anchor not found')

replacement = '''namespace WebCore {

// BB10BROWSER_TILE_COALESCE_V1: a later update which fully covers an older
// destination rectangle makes that older upload unobservable. Keep all
// partial and non-overlapping updates; this is deliberately not a generic
// dirty-rect merger.
static bool bb10TileUpdateCoalescingEnabled()
{
    static int enabled = -1;
    if (enabled < 0) {
        const char* value = getenv("BB10_WPE_COALESCE_TILE_UPDATES");
        enabled = value && !strcmp(value, "1");
        fprintf(stderr, "[WEBKIT] bb10 tile-coalesce enabled=%d\\n", enabled);
    }
    return enabled;
}

static unsigned long long bb10TileCoalescedUpdates;
static unsigned long long bb10TileCoalescedPixels;

void CoordinatedBackingStoreTile::addUpdate(Update&& update)
{
    unsigned removed = 0;
    unsigned long long savedPixels = 0;

    if (update.buffer && bb10TileUpdateCoalescingEnabled()) {
        for (size_t i = m_updates.size(); i; --i) {
            size_t index = i - 1;
            auto& previous = m_updates[index];
            if (!previous.buffer || previous.tileRect != update.tileRect
                || !update.sourceRect.contains(previous.sourceRect))
                continue;
            savedPixels += static_cast<unsigned long long>(previous.sourceRect.width())
                * static_cast<unsigned long long>(previous.sourceRect.height());
            m_updates.remove(index);
            ++removed;
        }
    }

    if (removed) {
        bb10TileCoalescedUpdates += removed;
        bb10TileCoalescedPixels += savedPixels;
        if (bb10TileCoalescedUpdates == removed || !(bb10TileCoalescedUpdates % 32)) {
            fprintf(stderr, "[WEBKIT] bb10 tile-coalesce removed=%u savedPixels=%llu totalRemoved=%llu totalPixels=%llu queued=%zu\\n",
                removed, savedPixels, bb10TileCoalescedUpdates,
                bb10TileCoalescedPixels, m_updates.size());
        }
    }
    m_updates.append(WTFMove(update));
}
'''
text = text.replace(function_anchor, replacement, 1)

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print('Applied superseded tile-update coalescing patch.')
PY

echo "TILE_COALESCE_PATCH_OK"
