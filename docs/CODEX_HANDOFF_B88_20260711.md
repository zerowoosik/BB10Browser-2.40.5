# BB10Browser 최신 변경·검증 인계 — b88 (2026-07-11)

이 문서는 `docs/CODEX_HANDOFF.md`의 b81 이후 변경분을 정리한 최신 델타
인계서다. 프로젝트의 전체 지뢰 지도·폴더 구조·기본 빌드 런북은 기존 문서를
계속 기준으로 삼되, **b82~b88의 현재 상태와 충돌하는 항목은 이 문서를 우선**한다.

작성 원칙:

- 저장소 커밋, 현재 코드, 실제 기기 로그로 확인된 내용만 확정으로 기록한다.
- 사용자 체감이나 단일 실행 결과는 `관측` 또는 `미확정`으로 구분한다.
- Codex/AI는 앱 강제종료, 원격 실행, 원격 재부팅을 하지 않는다.

## 1. 한눈에 보는 현재 상태

| 항목 | 현재 값 |
|---|---|
| 저장소 | `/Users/zerowoo6/blackberry/dev/BB10Browser` |
| 브랜치/HEAD | `main`, `812f2e6 b88: restore native fast profile and tap routing` |
| Windows 동기화 | `win/main`도 `812f2e6` |
| 설치 확인 기기 | Q20 `BLACKBERRY-2DEB` |
| 설치 버전 | `1.0.0.88`, `progress::100`, `result::success` |
| b88 BAR SHA-256 | `5fb6bacca81858e167fdac0a8c38f8ca8bab0aa8d061b64ecdb0a8cd136a4de6` |
| 엔진 | WPE WebKit 2.40.5, real baseline+DFG JIT 포함 |
| 물리 패널 | 720x720 |
| WebKit 표시 영역 | 720x640 (상단 네이티브 툴바 80px 제외) |
| 최신 관측 BootTime | `Jul 11 11:43:00 KST 2026` |
| 최신 관측 시각 | `Jul 11 18:33:38 KST 2026` |
| 최신 관측 상태 | 앱/WebProcess/NetworkProcess 실행 중, 커널 리셋 없음 |

현재 저장소는 clean 상태였고 b88 이후 소스 커밋은 없다. 다만 기기의
`ua.txt`에는 아래 저사양 UA A/B 값이 들어가 있다. 이는 **런타임 설정 실험**이며
BAR나 git 소스 변경이 아니다.

2026-07-11 저장소 정리에서 완료된 일회성 인계/체크포인트 문서와 미참조
카메라 캡처를 제거했고, Mac의 ignored `.bb10-build` 캐시 약 849MB도 삭제했다.
현재 git은 바이너리 라이브러리/BAR를 추적하지 않으며 제품 패키징은 standalone
JSC 경로 없이 WPE runtime 하나로 통일됐다. 실제 재빌드 자산은 Windows Docker
named volume에 유지된다.

```text
Mozilla/5.0 (Linux; Android 8.1.0; SM-J260N Build/M1AJB)
AppleWebKit/537.36 (KHTML, like Gecko)
Chrome/74.0.3729.157 Mobile Safari/537.36
```

## 2. 반드시 지킬 운영 경계

1. 디바이스 USB SSH는 **오직 `root@169.254.0.1`**을 사용한다.
   `169.254.0.2`는 의미가 없으므로 시도하지 않는다.
2. Windows 빌드 노드는 BB10Browser 작업에서
   **`WOOSIK@192.168.0.9`**를 사용한다.
3. 폰 재부팅이 필요하면 사용자에게 요청한다. AI가 원격 재부팅하지 않는다.
4. 앱 실행·종료도 사용자가 직접 한다. `slay`, launcher stop, 원격 launch를
   실행하지 않는다. 특히 GL 세션 강제종료는 드라이버 오염 전례가 있다.
5. WebKit/JIT 대형 빌드는 Docker **named volume**만 사용한다.
   WebKit 소스에 Windows bind mount를 사용하지 않는다.
6. 설치 전 `BB10Browser`, `WPEWebProcess`, `WPENetworkProcess`가 없는지 확인한다.

## 3. b82~b88 변경 이력

### b82 — 원격 리소스 캐시 비활성 (`f7e2088`)

- `cache-model=0` (`DOCUMENT_VIEWER`)을 기본으로 사용한다.
- 쿠키/localStorage 등 persistent website data context는 유지하지만 WebKit의
  약 55MB remote-resource disk cache population은 피한다.
- 목적은 `vm_pageio@301`/`devb-sdmmc` 커널 레이스와 겹치는 플래시 I/O를
  줄이는 것이다.
- `cache-model=1`은 반복 로드 속도 실험용일 뿐 현재 안정 기본값이 아니다.

### b83 — 딥 아이들 검은 화면 제거·업로드 밴드 노브 (`a46942a` 계열)

- b72의 deep-idle page hide를 제거했다. 페이지를 숨기면서 WebKit 타일이
  반납되어 검은 화면이 되고, 터치 wake가 실패하던 문제 때문이다.
- deep idle은 페이지를 visible로 유지한 채 500ms(2fps) 페이싱만 사용한다.
- `upload-band-kb.txt` / `BB10_WPE_UPLOAD_BAND_KB`를 추가했다.
  허용 범위는 32~1024KB다.
- 최초 JIT reconfigure는 LLInt extractor 링크/OfflineASM 문제로 실패했고
  `a41d775`에서 일단 빌드 가능한 C-loop 설정으로 되돌렸다.

### b84 — 실제 ARMv7 baseline+DFG JIT 빌드 성공 (`935a80e` 등)

핵심 스크립트:

```text
tools/wpe/Run-WPE2405JITBuildNoBind.ps1
tools/wpe/wpe-2405-jit-rebuild.sh
tools/wpe/wpe-webkit-qnx-offlineasm-globaladdr-patch.sh
tools/wpe/wpe-webkit-qnx-inlineasm-elf-patch.sh
```

- Docker named volume `bb10browser-workspace`와 `bb10-gcc9-work`만 사용한다.
- `docker cp`로 프로젝트 도구를 volume에 넣고, 결과 runtime만 Windows staging에
  다시 export한다. WebKit 소스 bind mount는 사용하지 않는다.
- CMake 상태를 다음과 같이 강제·검증한다.

```text
ENABLE_JIT=ON
ENABLE_DFG_JIT=ON
ENABLE_FTL_JIT=OFF
ENABLE_C_LOOP=OFF
```

- LLInt extractor의 빠진 `pcre2`, `gmodule`, `ffi`, `intl` 링크 closure를
  생성된 Ninja에 보강한다.
- QNX ARM OfflineASM의 `globaladdr` 처리와 QNX inline assembly의 ELF 분류를
  패치했다.
- 실제 JIT 코드가 실행될 때 필수인 QNX `msync(MS_INVALIDATE_ICACHE)`
  cacheFlush 패치를 매 빌드 전에 재적용·검증한다.
- 빌드는 `ARMv7Assembler`, `ExecutableAllocator`, `JITCode` 문자열과 C-loop
  상태를 검사한 뒤 `WPE_2405_JIT_BUILD_OK`를 출력해야 성공이다.
- 최신 기기 로그는 앱 측 `baseline=1 dfg=1`, 자식 wrapper 측
  `jsc_jit=true jsc_dfg=true`를 모두 확인했다.

> **중요한 역사 정정:** b84 성공 전에는 현재 WPE 바이너리를 JIT가 없는
> C-loop로 판정한 작업 문서가 있었으나, 목적 달성 후 저장소 정리에서 삭제했다.
> 필요하면 `8f32dcf`와 b84 커밋 기록을 참고한다.

### b85 — 시작·페이지 처리 비용 절감 (`3ad251d`)

- 앱 DEBUG 컴파일도 `-O2`를 사용하도록 변경했다.
- 네이티브 로딩 프레임을 runtime prefault 전에 먼저 표시한다.
- production startup에서 중복 standalone JSC prefault/smoke를 제거했다.
- WebKit stdout console forwarding을 껐다.
- console-message 콜백은 초당 1회 제한으로 구현했지만 최신 b88 로그에서는
  `connected=0 signal_id=0`이었다. 즉 현재 실기기에서는 console 1Hz가 연결된
  것이 아니라 console forwarding 자체가 꺼진 상태다.
- `FAST_PAGE_POLICY`를 commit/load-finished에 적용한다.
  - Malgun Gothic 우선 사용
  - font preload 태그 제거
  - 대부분의 CSS animation/transition 단축
  - 비제어 media defer
  - 알려진 광고 iframe 제거
- 위 정책은 commit 이후 실행되므로 이미 시작된 웹폰트 요청을 막지는 못한다.

### b86 — 스크롤 충돌·첫 페인트 커버 수정 (`23e24d6`)

- 같은 제스처를 touch-motion과 wheel-axis 양쪽으로 보내던 이중 입력을 제거했다.
  이중 경로가 서로 반대 방향으로 스크롤을 적용하던 원인이었다.
- production의 중복 local HTML navigation을 제거했다.
- 밝은 네이티브 cover를 유지하다가 Performance FCP가 확인되면 WebKit 화면을
  노출한다. 검은 초기 프레임 대신 상태가 보이는 로딩 화면을 제공한다.
- FCP probe는 최대 1Hz로 제한한다.

### b87 — Berry 스타일 절반 해상도 실험 (`90c9030`, 현재 기본 아님)

- `render-downscale=200`, `device-scale-factor=2`, Nicosia painting thread 0을
  시험했다.
- 로그상 WebKit surface는 360x320이었다.
- 사용자 관측: UI/아이콘이 커지고 표시 정보량이 감소했으며 글자가 흐렸다.
  속도 이득은 뚜렷하지 않았다.
- touch hit-test 좌표도 절반 해상도/DSF 조합에서 의심됐다.
- 따라서 b88에서 current profile로 사용하지 않는다.

### b88 — 네이티브 fast profile·탭 라우팅 (`812f2e6`)

- `APP_VERSION=b88`, BAR `buildId=88`.
- 렌더를 720x640, scale factor 1, zoom 100%로 복귀했다.
- Nicosia painting worker 1개를 사용한다.
- JSC RAM cap 기본을 512MB로 올렸다.
- superseded tile update coalescing을 기본 활성화했다.
- frame fence interval 기본을 3에서 4로 완화했다.
  - fence=1은 과거 확정 사망 조합이므로 여전히 금지다.
  - fence=3은 안정 기준선이고, fence=4는 현재 실험값이다.
- raw touch MOVE 로그는 최대 1Hz로 샘플링한다. 최신 touch.log에서 내부 MOVE
  count가 141까지 증가한 동안 대표 MOVE만 기록된 것을 확인했다.
- 자연스러운 스크롤 방향을 기본값으로 수정했다.
- 탭은 pointer click 단일 경로로 보낸다.
- `target=_blank`를 `_self`로 바꾸고 `window.open(url)`을
  `location.assign(url)`으로 보내 단일 탭 브라우저에서 링크를 유지한다.

## 4. 현재 기기 설정값

경로:

```text
/accounts/1000/shared/misc/BB10browser/
```

| 파일 | 값 | 의미/상태 |
|---|---:|---|
| `render-downscale.txt` | `100` | 네이티브 1:1 렌더 |
| `device-scale-factor.txt` | `1` | CSS/device scale 1 |
| `nicosia-painting-threads.txt` | `1` | painting worker 1 |
| `zoom-level.txt` | `100` | 페이지 확대 없음 |
| `scroll-invert.txt` | `off` | 자연스러운 손가락 방향 |
| `upload-band-kb.txt` | `512` | 현재 공격적 업로드 밴드 |
| `upload-budget.txt` | `67108864` | 64MB마다 업로드 glFinish drain |
| `gpu-fence.txt` | `4` | 매 4번째 frame complete에서 glFinish |
| `jsc-jit.txt` | `dfg` | baseline+DFG 허용 |
| `jsc-ram.txt` | `512` | JSC RAM cap 512MB |
| `tile-coalesce.txt` | `on` | 중복 tile update 합치기 |
| `active-frame-ms.txt` | `33` | active 약 30fps |
| `min-frame-ms.txt` | `33` | startup frame 하한 33ms |
| `cache-model.txt` | `0` | remote resource cache off |
| `page-cache.txt` | `off` | back/forward page cache off |
| `ua.txt` | Android 8.1 / Chrome 74 | **현재 A/B 실험값** |

동적 페이싱은 load/active 33ms, idle 99ms, deep-idle 500ms로 변한다.
child stdio는 기본 `/dev/shmem/wpe-child-*`에 기록되어 재부팅 시 사라진다.
사용자 결정에 따라 `debug.log`만 buffered flash black box로 유지한다.

## 5. 실기기 검증 결과

### 5.1 b88 기본 Chrome 120 실행

적용 UA:

```text
Android 10 / Chrome 120 (기본값)
```

| 지표 | 값 |
|---|---:|
| FCP | 7,107ms |
| native loading cover | 8,323ms |
| waterfall span | 18,619ms |
| CPU측 gap | 11,582ms |
| network busy | 7,037ms |
| DOMContentLoaded | 13,968ms |
| loadEvent | 18,722ms |

판독:

- 전체의 약 62%가 network가 아닌 CPU/메인스레드 공백이다.
- 절반 해상도 b87과 네이티브 b88의 전체 차이는 수백 ms 수준으로 작았다.
- 속도의 주 병목은 fence/band보다 JS·style·layout·hydration 쪽이다.
- 최신 세션에서 `POISONED`, `STORM`, upload-fail, GL error는 없었다.
- child log는 `eglSwapInterval(1)` 성공, `texGL ... err=0x0`, WebProcess
  footprint 약 120MB를 기록했다.
- 해당 세션은 약 50초 뒤 navigator exit로 정상 종료됐다. 장시간 soak 근거는
  아니지만 크래시 종료는 아니다.

### 5.2 Android 8.1 / Chrome 74 UA 1회차

UA가 앱 설정과 실제 WebView에 적용된 것을 `GATE5_UA_CONFIG`와
`GATE5_UA_OK` 양쪽에서 확인했다.

| 지표 | Chrome 120 | Chrome 74 | 변화 |
|---|---:|---:|---:|
| FCP | 7,107ms | 6,216ms | 891ms 개선 |
| loading cover | 8,323ms | 6,342ms | 1,981ms 개선 |
| CPU측 gap | 11,582ms | 10,341ms | 1,241ms 개선 |
| network busy | 7,037ms | 7,972ms | 935ms 악화 |
| waterfall span | 18,619ms | 18,313ms | 306ms 개선 |
| loadEvent | 18,722ms | 18,573ms | 149ms 개선 |

판정:

- 첫 표시가 빨라진 것은 유망하지만 전체 loadEvent는 사실상 동일하다.
- 네이버가 보내는 vendor/main JS, CSS, webfont 리소스는 거의 같았다.
  즉 Chrome 74가 별도 경량 페이지를 받았다는 증거는 없다.
- n=1이므로 실행 편차를 제외할 수 없다. 같은 UA cold launch 2회가 더 필요하다.
- 현재 UA를 최종 기본값으로 확정하지 않는다.

### 5.3 링크 이동

- 로드 완료 뒤 `GATE9_TOUCH_TAP_CLICK web=247,361`이 기록됐다.
- 약 2.65초 뒤 WebKit navigation start가 발생했고 네이버 블로그 제목으로
  commit/FCP/load-finished가 모두 완료됐다.
- 따라서 b88의 single-tab 링크 라우팅은 이 표본에서는 동작했다.
- 단, content-initiated 두 번째 navigation에서 기존
  `browser_load_started_ms`가 초기화되지 않아 `elapsed_ms=136263`으로
  120초 timeout 경고가 즉시 발생했다. 현재 timeout은 nondestructive라 실제
  로드는 완료됐지만, 다음 앱 수정에서 타이머를 navigation start마다 리셋해야 한다.

### 5.4 메모리·안정성

- Chrome 74 실행 중 free memory는 대체로 849~968MB였고 650MB guard보다 높았다.
- drain watchdog stage 1이 한 번 관측됐지만 stage 0 recovered로 복귀했다.
- 최신 관측에서 커널 리셋, poisoned renderer, GL failure storm은 없었다.
- 이것은 장시간 안정성 확정이 아니다. fence=4, band=512KB, budget=64MB 조합은
  최소 3회 반복/누적 soak로 판정해야 한다.

## 6. 맑은고딕과 원격 웹폰트의 정확한 상태

2026-07-11 기기에서 다음 파일을 직접 확인했다.

```text
/base/usr/fonts/font_repository/monotype/malgun.ttf
/base/usr/fonts/font_repository/monotype/malgunbd.ttf
/base/usr/fonts/font_repository/linked_fonts/malgun-Medium.ltt
```

WPE child wrapper가 생성하는 Fontconfig 설정은 `/base/usr/fonts`를 검색한다.
따라서 맑은고딕을 다운로드하거나 BAR에 복제할 필요가 없다.

그러나 `font-family: 'Malgun Gothic'`을 commit 후 강제하는 것과 네이버의
원격 웹폰트 요청을 막는 것은 별개다. 최신 워터폴에서도
`ssl.pstatic.net/static/www/m-new/uit/webfont` 요청 두 개가 각각 약 2.5초
걸렸다. commit 시점의 preload 태그 삭제는 이미 시작된 요청을 취소하지 못한다.

다음 font A/B를 구현한다면:

1. UA를 먼저 기본값으로 되돌려 변수를 분리한다.
2. document-start user style/script 또는 resource 단계 filter로 system font를
   적용하고 font preload/request를 조기에 막는다.
3. icon font까지 막아 아이콘이 사라지지 않도록 text font와 구분한다.
4. Chrome 120 기준과 FCP/waterfall을 비교한다.

현재 소스에는 document-start user-content API 배선이 없다. font 조기 차단은
아직 구현되지 않았다.

## 7. 현재 남은 작업 큐

### 우선순위 0 — 안정성 유지

- 사용자가 앱을 직접 종료·재실행한다.
- 동일 설정으로 최소 3회, 각 실행에서 load→scroll→link→idle을 확인한다.
- BootTime 변화, `POISONED`, `STORM`, upload-fail을 계속 확인한다.
- 이상 발생 시 첫 rollback은 `gpu-fence=4 → 3`이다. fence=1은 시도하지 않는다.

### 우선순위 1 — UA A/B 완료

- Android 8.1/Chrome 74 cold launch 2회 추가.
- FCP, cover, gap, network busy, loadEvent의 중앙값을 Chrome 120과 비교한다.
- 동일 리소스가 계속 내려오고 이득이 재현되지 않으면 `ua.txt`를 제거해
  기본 Android 10/Chrome 120으로 복귀한다.

### 우선순위 2 — 두 번째 navigation 타이머 수정

- WebKit `load_event == 0`에서 navigation별 start/timeout 측정값을 리셋한다.
- 초기 자동 load와 content-initiated link navigation을 같은 방식으로 기록한다.
- 기능 자체는 동작하므로 수정 후 링크 탭 3회로 회귀검증한다.

### 우선순위 3 — system font / webfont 조기차단 A/B

- 내장 Malgun Gothic을 사용한다. 폰트 다운로드·BAR 포함은 하지 않는다.
- 먼저 optional knob로 구현하고 기본 off에서 비교한다.
- 아이콘 손실 여부를 반드시 육안 확인한다.

### 보류

- 광고·분석 스크립트 추가 차단: 사용자 요청으로 보류.
- 애니메이션 추가 변경: 사용자 요청으로 보류.
  단, b85의 기존 CSS animation/transition 단축은 현재 들어 있다.
- WPE 2.42/2.44 업그레이드: 즉시 트랙에서는 보류.
- `cache-model=1`: 반복 로드 속도보다 I/O 안정성이 우선이므로 기본 전환 금지.

## 8. 빌드·검증 포인터

### 실제 JIT/WPE 재빌드가 필요한 경우

Windows PowerShell에서 프로젝트 도구를 named volume에 복사하고 빌드한다.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass `
  -File C:\bb10dev\BB10Browser\tools\wpe\Run-WPE2405JITBuildNoBind.ps1
```

성공 문자열:

```text
JIT_BINARY_VERIFY ...
CACHEFLUSH_SOURCE_VERIFY qnx_msync=present
WPE_2405_JIT_BUILD_OK
WPE_2405_JIT_EXPORT_OK
```

앱 `main.c`만 바뀌는 경우에는 WebKit 전체 재빌드가 필요 없다. Windows의
기존 runtime staging을 사용해 BAR만 다시 패키징한다.

### 로그 위치

```text
/accounts/1000/shared/misc/BB10browser/debug.log
/accounts/1000/shared/misc/BB10browser/touch.log
/dev/shmem/wpe-child-0-*.stderr.log
/dev/shmem/wpe-child-1-*.stderr.log
/var/log/kringbuffer_reset_preserved.tmp
```

판독 핵심:

- 설치: PPS `actual_app_version`, `progress::100`, `result::success`
- JIT: 앱 `GATE8_JSC_JIT` + child wrapper `jsc_jit/jsc_dfg`
- 렌더: `GATE9_RENDER_SCALE`, `GATE9_DEVICE_SCALE_APPLIED`
- 성능: `GATE0_LOADING_COVER_HIDE`, `GATE6_WATERFALL`
- 종료: `NAVIGATOR_EXIT_RECEIVED → GATE9_EXIT_QUIESCE → shutdown start`
- 커널 사망: BootTime 변화 + preserved kring의 `vm_pageio@301`/ASPACE/PID-TID

## 9. 문서 우선순위

1. 이 문서 — b82~b88 및 2026-07-11 최신 실기기 결과
2. `docs/CODEX_HANDOFF.md` — 전체 프로젝트 지도·지뢰·기본 런북
3. `docs/PORTING_GATES.md` — 전체 포팅 게이트
4. `docs/JSC_GATE.md`, `docs/WPE_GATE.md`, `docs/WEBKIT_SOURCE_GATE.md` —
   저수준 포팅 근거

다음 작업자는 기존 문서의 금지사항을 지키되, 현재 버전·JIT·렌더·fence·UA
상태는 이 문서를 기준으로 해야 한다.
