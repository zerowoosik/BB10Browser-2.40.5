# AdGuard filter snapshot

BB10Browser b118 bundles a conservative WebKit content-blocker snapshot made
from the current official AdGuard Base, Mobile Ads, Tracking Protection, and
List-KR Classic lists. The primary snapshot does not include CSS selector
actions, AdGuard CoreLibs, scriptlets, ExtendedCSS, HTML filtering, redirects,
header rewriting, or any service that receives browsing traffic.

## Snapshot

- Date: 2026-07-13
- Converter: AdguardTeam/SafariConverterLib v4.3.0
- Compatibility target: Safari 13 content-blocker schema, used as the legacy
  subset accepted by WPE WebKit 2.40.5
- Selection: AdGuard core network rules and exceptions explicitly marked
  third-party (`$third-party` or `$3p`), plus SafariConverter-compatible basic
  List-KR network block and exception rules
- Final WebKit rules: 6,768 total (6,707 `block`, 61
  `ignore-previous-rules`)
- Primary CSS/cosmetic rules: 0
- Legacy manual fallback: 38 rules kept only in
  `assets/content-blocker-fallback.json`; they are not part of the primary
  snapshot
- Final size: 1,063,623 bytes
- SHA-256:
  `83dea6715bc526b1e1e067592da8dfc06c99aad9bd182e5cd91aac1650cd95df`

The full official Base and Tracking lists each exceed the legacy 50,000-rule
limit after conversion. Truncating them is unsafe because exception rules can
be discarded at the limit. The b118 profile therefore keeps only the
conservative third-party AdGuard core subset. Core and List-KR are converted
independently, then all block entries are placed before all
`ignore-previous-rules` entries. The legacy 38-rule manual policy remains a
fallback only and is not prepended to this primary snapshot.

## Sources

- AdGuard Base filter 2.4.76.96, updated 2026-07-13T01:39:05Z
- AdGuard Mobile Ads filter 2.0.70.81, updated 2026-07-10T14:59:00Z
- AdGuard Tracking Protection filter 2.1.7.11, updated
  2026-07-13T00:43:06Z
- List-KR Classic filter list 2.0.24.71
- AdguardTeam/SafariConverterLib v4.3.0

The source lists and converter are GPL-3.0. The filter licenses are kept at
`licenses/AdGuardFilters-GPL-3.0.txt` and `licenses/List-KR-GPL-3.0.txt`. The
generated rules remain a separate data asset from the browser source.

## Runtime update contract

Runtime updates are disabled by default. A future server may publish an HTTPS
INI manifest with the following fields:

```ini
[filter]
schema=1
revision=2026071302
version=2026.07.13.2
url=https://example.com/bb10/content-blocker.json
sha256=<64 lowercase hex characters>
size=<bytes>
identifier=bb10browser-general-<version>-<sha-prefix>
```

The app downloads candidates to RAM, checks version, size, same-host HTTPS and
SHA-256, compiles without changing the active page, and only activates a
successful candidate on the next application launch. `filter-update.txt=off`
disables network checks and `filter-source.txt=bundled` forces the packaged
snapshot.

### Runtime knobs (b118)

All knobs live under `/accounts/1000/shared/misc/BB10browser/`.

- `filter-update.txt`: default `off`. Set to `on` only after a manifest server
  exists. The off path performs no updater network request and creates no
  updater state file.
- `filter-update-url.txt`: HTTPS URL of the INI manifest above. The rules URL
  and final response URL must use the same host as this manifest URL.
- `filter-source.txt`: default `auto`. Set to `bundled` to ignore an installed
  update and force the BAR snapshot on the next application launch.

Checks run only after the first page reaches load-finished and at most once per
seven days. Manifest and rules downloads stay in `/dev/shmem`; the manifest is
limited to 16 KiB and rules to 8 MiB. Only a size/SHA-256 verified rules file is
copied into app data. Compilation never changes the current page: a successful
candidate becomes active on the next launch.

The primary bundled filter receives a maximum 300 ms compiled-store lookup
window before the first navigation. On a first-run miss, b118 compiles it for
the next launch and starts `assets/content-blocker-fallback.json` immediately.
Results arriving after the 300 ms window are not added to the current page.
