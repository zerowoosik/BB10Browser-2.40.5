# BB10Browser — 최신 인계 문서 (b117, 2026-07-13)

이 문서는 BB10Browser의 유일한 canonical 인계서다. b81 기반의 과거 handoff와
완료된 JSC/WPE/WebKit 중간 gate 문서는 현재 코드·빌드 스크립트에 반영된 뒤
삭제했다. 현재 상태, 금지사항, 빌드 경로와 다음 작업은 이 파일만 기준으로 삼는다.

작성 원칙:

- 저장소 커밋, 현재 코드, 실제 기기 로그로 확인된 내용만 확정으로 기록한다.
- 사용자 체감이나 단일 실행 결과는 `관측` 또는 `미확정`으로 구분한다.
- Codex/AI는 앱 강제종료, 원격 실행, 원격 재부팅을 하지 않는다.

## 1. 한눈에 보는 현재 상태

| 항목 | 현재 값 |
|---|---|
| 저장소 | `/Users/zerowoo6/blackberry/dev/BB10Browser` |
| 앱 실행 코드 기준 | `5a8e5fd` (b117 Google 기본 시작 페이지, buildId 117) |
| WPE runtime 기준 | b113 Soup3+nghttp2 API2 DSO 보존 + b115 GLib posix_spawn |
| 설치 확인 기기 | Q20 `BLACKBERRY-2DEB` |
| 현재 설치 버전 | `1.0.0.117`, `progress::100`, `result::success` |
| b114 보존 BAR | `C:\bb10dev\BB10Browser\archive-b114-rollback.bar`, SHA-256 `076dc26991c07c2bb4d5818db85dbfadaf33dcff23b0bfaa165c003f719cfe80` |
| b115 BAR | `1.0.0.115`, 42,543,989 bytes, SHA-256 `774a2b0e4cffb7a9ef6fffc5289696f61f53a386727dbfda440deda1f2e93acf` |
| b116 BAR | `1.0.0.116`, 42,548,307 bytes, SHA-256 `9e37e43a240263fcc946a1febd972a629fe1491179e1b6d228fdad64b732721e` |
| b117 BAR | `1.0.0.117`, 42,548,304 bytes, SHA-256 `b0535174bc6c866da2d777279dc04fcebb90502c58eb32362df3aa99574c7d2e` |
| 패키징 API2 WebKit DSO | 40,127,420 bytes, SHA-256 `dd0db08786b273f49517368d7f87b0e42d5f1f72430b12bfc0a3bebdb5c35a4f` |
| 엔진 | WPE WebKit 2.40.5, real baseline+DFG JIT 포함 |
| 물리 패널 | 720x720 |
| WebKit 표시 영역 | 720x640 (상단 네이티브 툴바 80px 제외) |
| 최신 관측 BootTime | `Jul 12 22:51:27 KST 2026` |
| 최신 관측 시각 | `Jul 13 00:17 KST 2026` |
| 최신 관측 상태 | b117 Q20 설치 완료, 앱 미실행 |

현재 기기에는 b117이 설치돼 있다. PPS에서 `actual_app_version::1.0.0.117`,
`progress::100`, `result::success`를 확인했다. AI는 앱을 강제종료하거나 실행하지
않았다.

2026-07-11 저장소 정리에서 완료된 일회성 인계/체크포인트 문서와 미참조
카메라 캡처를 제거했고, Mac의 ignored `.bb10-build` 캐시 약 849MB도 삭제했다.
현재 git은 바이너리 라이브러리/BAR를 추적하지 않으며 제품 패키징은 standalone
JSC 경로 없이 WPE runtime 하나로 통일됐다. 실제 재빌드 자산은 Windows Docker
named volume에 유지된다.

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

## 검증된 지뢰와 금지사항

아래 항목은 과거 실기기 사망·화면 손상·빌드 실패를 재현한 뒤 수정한 내용이다.
코드가 정리됐다는 이유로 우회책을 제거하지 않는다.

| # | 회귀/킬러 | 현재 보호장치 |
|---:|---|---|
| 1 | 큰 단일 texture upload가 Adreno 225 queue를 과부하시킴 | upload band 분할 유지. 현재 512KB는 실험값이며 이상 시 128/256KB로 rollback |
| 2 | band별 `glGetError` 제거 시 upload 폭주 | QNX upload 경로의 band별 오류 확인 유지 |
| 3 | `GL_EXT_unpack_subimage` stride 손상 | QNX에서 unpack-subimage 강제 비활성 |
| 4 | 프레임당 upload 총량 무제한 | `BB10_WPE_UPLOAD_FINISH_BYTES` drain 유지. 현재 64MB는 실험값, 안정 기준은 더 낮음 |
| 5 | ARM JIT cacheFlush가 Linux syscall을 QNX 커널에 실행해 hard reset | `msync(MS_INVALIDATE_ICACHE)` 패치 필수 |
| 6 | process wrapper가 `JSC_useJIT=false`를 덮어써 JIT가 가짜 활성처럼 보임 | wrapper는 앱 설정을 존중하고 overwrite하지 않음 |
| 7 | `gpu-fence=1`과 upload drain 조합이 첫 paint에서 사망 | fence 1 금지. fence 3은 안정 기준, 현재 fence 4는 실험값 |
| 8 | texture 할당 직후 `glFinish` 추가가 사망을 유발 | allocation 경로 glFinish 금지 |
| 9 | 물리키 전역 단축키가 reload/mode 전환을 폭주시킴 | 키는 WebView로 전달 |
| 10 | 짧은 scroll을 tap으로 오인해 링크가 열림 | 20px slop + 350ms tap gate |
| 11 | `JSC_watchdog` timer가 앱 smoke VM 종료 뒤 발화해 segfault | JSC watchdog 환경변수 금지 |
| 12 | Adreno 2xx EGL fence sync/timestamp query 경로 | EGL sync와 timestamp query 추가 금지 |
| 13 | pixman이 QNX CPU를 인식하지 못해 NEON이 영구 비활성 | QNX NEON 감지 패치 유지 |
| 14 | 재링크된 `libz` NEEDED에 `/workspace` 절대경로가 박힘 | `fix-libz-needed.py`를 매 WPE relink 뒤 실행 |
| 15 | `slay`/launcher stop/원격 재부팅으로 GL session을 강제종료하면 다음 실행이 오염 | 사용자가 앱 종료·재부팅. AI 원격 제어 금지 |
| 16 | 부팅 직후 앱 실행 시 reset 확률 증가 | 부팅 후 최소 2~3분 대기 |
| 17 | 줄마다 이중 로그+fsync와 잘못된 child-log tail seek가 `devb-sdmmc`를 폭주시킴 | debug.log 32KB/최대 5초 buffer, child log RAM, fsync storm 금지 |
| 18 | native BPS busy-spin과 매-loop Screen swap이 WPE 페이싱을 우회해 Screen/커널을 압박 | b80 event wait·dirty-only swap·RAM pacing 유지 |
| 19 | deep-idle page hide가 타일을 반납해 검은 화면이 되고 touch wake가 실패 | page hide 제거, visible 상태에서 2fps만 적용 |
| 20 | WebKit DSO 세 벌과 다른 inode prefault가 BAR/설치 용량과 demand paging을 중복 | canonical `libWPEWebKit-1.0.so.3` 한 벌만 패키징·prefault |

외부 드라이버 교체는 해결책이 아니다. freedreno는 Linux DRM 기반이며 현재 QNX
Screen/EGL 스택의 drop-in 대체물이 아니다.

## 3. b82~b90 변경 이력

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

### b89 — DSO strip·JSC/DNS 노브·Nettle QNX dispatch (`bc871f1`)

- WebKit의 named-volume 원본은 보존하고 BAR staging의
  `libWPEWebKit-1.0.so.3`에만 `ntoarmv7-strip --strip-unneeded`를 적용한다.
  - 원본: 60,665,168 bytes
  - staging: 36,795,996 bytes
  - 절감: 23,869,172 bytes (약 22.8MiB)
  - `.symtab`/일반 `.strtab`은 제거되고 `.dynsym`/`.dynstr`과 공개 WebKit API는
    유지되는 것을 `readelf`로 확인했다.
- 앱-only JSC 계측/정책 노브를 추가했다.
  - `jsc-compile-report.txt=off|baseline|dfg|all` (기본 off)
  - `jsc-jit-scale.txt=100|75|50` (기본 100)
  - compile report는 `/dev/shmem` child stderr에 기록되며 측정 부하가 있으므로
    진단 실행 뒤 반드시 off로 되돌린다.
- `dns-prefetch.txt=off|naver`를 추가했다(기본 off). `naver`는 첫 navigation 전
  Naver/Pstatic 7개 호스트에 `webkit_web_context_prefetch_dns()`를 호출한다.
  DNS만 미리 풀며 TCP/TLS 연결을 미리 만들지는 않는다.
- QNX Nettle 3.8.1에서 `secure_getenv()` 부재 때문에
  `NETTLE_FAT_OVERRIDE`가 항상 무시되던 문제를 수정했다.
  - `nettle-mode.txt=armv7-neon|legacy` (기본 armv7-neon)
  - 기본값은 `NETTLE_FAT_OVERRIDE=arch:7,neon`을 자식 프로세스에 전달한다.
  - `legacy`는 override를 제거하는 즉시 rollback이다.
  - Nettle만 증분 재빌드했으며 WebKit 전체 재빌드는 하지 않았다.
  - 런타임 `libnettle.so.8` SHA-256:
    `cb37d36affd85d575c191a6b0623c9c5e53576fd907f08d724d9af16427fca1c`
- ARM용 AES-128/SHA-256 standalone microbenchmark도 생성했다. Windows 위치는
  `.bb10-build/nettle-benchmark/nettle-benchmark`다. writable storage로 복사한
  ELF는 BB10 신뢰 실행 정책에 막혀 실행되지 않아 b90에서 앱 내장형으로 바꿨다.

### b90 — 서명된 앱 내 Nettle microbenchmark

- BB10 신뢰 실행 정책이 writable storage로 복사한 외부 ELF를 거부하므로 기존
  AES-128/SHA-256 benchmark를 메인 앱에 직접 내장했다.
- `nettle-benchmark.txt=on`일 때 WebKit 시작 전에 현재 Nettle dispatch profile로
  AES-128과 SHA-256을 각각 64MiB 처리하고 `debug.log`에 MB/s를 기록한다.
- Nettle dispatch는 첫 crypto 호출 뒤 process-global로 고정되므로
  `nettle-mode.txt=armv7-neon`과 `legacy`를 각각 별도 앱 실행으로 측정한다.
- 기본값은 `off`이며, 꺼진 상태에서는 benchmark용 할당이나 crypto 호출이 없다.
- Q20 실기기 A/B 결과:

| profile | AES-128 | SHA-256 | 두 작업 합계 시간 |
|---|---:|---:|---:|
| `armv7-neon` | 45.36MB/s | 40.32MB/s | 2.998초 |
| `legacy` | 44.19MB/s | 53.26MB/s | 2.650초 |

  AES는 NEON이 2.6% 빠른 정도였지만 SHA-256은 legacy가 32.1% 빨랐다.
  합계 시간도 legacy가 11.6% 짧으므로 현재 Q20은 `legacy`를 유지한다.
  같은 두 실행의 페이지 지표도 legacy가 FCP 6.235초/전체 18.322초로,
  armv7-neon의 6.679초/19.240초보다 빨랐지만 페이지 지표는 각 1회라 참고값이다.

### b91 — document-start 경량화·FCP cover·preconnect 노브

- WPE 재빌드 없이 WebKit user-content API를 앱에서 동적 해석해 첫 navigation 전에
  정책을 설치한다.
- `document-start-fast-policy.txt=on|off` (기본 on): document-start에서 시스템
  Malgun Gothic을 우선하고 CSS animation/transition을 즉시 단축한다. 아이콘 계열
  class는 글꼴 강제 대상에서 제외한다. font preload 노드는 초기/동적 삽입 모두
  제거하지만 일반 CSS/JS/이미지나 아이콘 폰트 전체를 차단하지 않는다.
- `loading-cover-poll-ms.txt=100..2000` (기본 500): FCP 확인 주기를 기존 고정
  1000ms에서 설정 가능하게 했다. 250ms A/B로 실제 페이지는 그대로 두고 이미
  그려진 WebKit surface를 네이티브 cover 뒤에서 늦게 노출하던 지연만 줄인다.
- `preconnect.txt=off|naver` (기본 off): `naver`에서 document-start에
  `ssl.pstatic.net`, `mm.pstatic.net` 두 호스트만 preconnect한다. DNS-only인
  `dns-prefetch.txt`와 별개이며, 연결 폭증을 피하려고 두 핵심 호스트로 제한했다.
- 이번 빌드는 1~3번 앱-only A/B만 포함한다. 호스트당 연결 수와 memory-only cache는
  실기기 결과를 본 뒤 WPE 빌드 단계에서 진행한다.

### b92 — JSC 저비용 A/B 노브

- WPE/JSC 라이브러리는 재빌드하지 않고 앱이 자식 프로세스 환경을 설정하는 노브만
  추가한다. 이 BAR를 한 번 설치한 뒤에는 파일 변경과 앱 재실행만 필요하다.
- `jsc-regexp-jit.txt=off|on` (기본 off): Yarr RegExp JIT를 독립적으로 시험한다.
- `jsc-concurrent-jit.txt=off|on` (기본 off): JIT 백그라운드 컴파일을 독립적으로
  시험한다. 듀얼코어 활용 가능성이 있지만 동시부하·안정성 때문에 반드시 단독 A/B한다.
- `jsc-baseline-threshold.txt=default|10..5000`: Baseline warm-up threshold의
  pre-scale 값을 설정한다.
- `jsc-dfg-threshold.txt=default|20..20000`: DFG warm-up/long-warm-up/soon
  threshold의 공통 pre-scale 값을 설정한다.
- 개별 threshold에는 `jsc-jit-scale.txt`가 추가로 곱해진다. 예를 들어 threshold
  500, scale 75면 유효값은 약 375다. 첫 b92 검증은 개별 threshold default,
  RegExp/Concurrent off를 유지하고 scale 75만 시험한다.

### b93 — Term49 한글 입력·터치 피드백·60fps 페이싱

- Term49 `src/hangul.c`의 두벌식 조합 로직을 앱에 이식했다. `Shift+Space`가
  한/A를 전환하며, 현재 상태는 네이티브 상단 툴바 우측에 항상 표시된다.
  조합된 한글은 현재 포커스된 Web input/textarea/contenteditable에 삽입되고
  bubbling `input` 이벤트를 발생시켜 React 계열 입력 필드도 갱신한다.
- `hangul-input.txt=on|off` (기본 on): 한글 입력기와 한/A 표시 전체를 제어한다.
- `touch-highlight.txt=on|off` (기본 on): 실제 hit-test된 DOM 요소에 파란
  outline을 표시한다. 스크롤 판정 시 즉시 제거하고 tap은 180ms 유지한다.
- `active-frame-ms.txt`의 코드 기본값을 16ms로 변경해 터치/스크롤 활성 구간을
  약 60fps로 만든다. 유휴는 최소 100ms, deep idle은 500ms로 유지한다.
- `loading-frame-ms.txt=16..100` (기본 33): 로딩 구간만 별도로 조절한다.
- `all-frame-ms.txt=off|16..100` (기본 off): 값이 있으면 loading/active/idle/
  deep-idle을 모두 덮어쓴다. `16`은 전 구간 약 60fps지만 지속 GPU 부하와
  안정성 위험이 있으므로 명시적 실험값이다.
- 모두 앱 단독 변경이며 WPE/JSC 라이브러리 재빌드는 필요 없다.

### b94 — 안정된 툴바·진행률·클릭 피드백·Backspace

- 터치 강조는 아무 DOM 요소나 잡지 않는다. 실제 `click` 이벤트의 대상이
  `a/button/input/select/textarea/label/summary/[role=button]/[onclick]` 중 하나일
  때만 1px cyan outline을 160ms 표시한다. 스크롤 시작 시에는 즉시 제거한다.
- 첫 콘텐츠가 표시된 뒤에는 다음 navigation에서 전체 loading cover를 다시
  올리지 않는다. 기존 WebKit 화면과 검은 상단 툴바를 유지하고 툴바만 갱신해
  cover/toolbar가 번갈아 나타나는 현상을 없앤다.
- `webkit_web_view_get_estimated_load_progress()`를 optional symbol로 연결하고
  200ms 주기·5% 단위로 툴바에 `Loading N%`와 3px progress bar를 표시한다.
  심볼이 없으면 start 5% / commit 50% 이벤트 기반 fallback을 사용한다.
- navigation 시작 때마다 timeout clock을 초기화한다. b93 로그의 두 번째 이동에서
  이전 시작시간을 재사용해 즉시 `Still loading after 120s`가 뜨던 오류를 수정했다.
- Q5 물리 Backspace는 `sym=61448(0xF008)`이다. 이 값을 명시적으로 인식하고
  현재 Web input/textarea/contenteditable에서 selection-aware backward delete와
  bubbling `input` 이벤트를 발생시킨다. 길게 누른 반복 입력도 허용한다.
- 모두 앱 단독 변경이며 WPE/JSC 라이브러리 재빌드는 필요 없다.

### b95 — 한국어 선호 언어·Term49 상태 배지·클릭 전달 보강

- `language.txt=ko-KR|en-US`를 추가하고 기본값을 `ko-KR`로 했다. QNX에는
  사용할 수 있는 locale catalogue가 없어 `LANG=ko_KR.UTF-8`만으로는 실패한다.
  대신 자식 프로세스에 `LANGUAGE=ko_KR:ko:en_US:en`을 전달하고 document-start
  스크립트에서 `navigator.language(s)`도 같은 순서로 맞춘다. 서버의 실제
  `Accept-Language` 반영 여부는 설치 후 실기기에서 판정하며, 실패하면 WPE
  NetworkProcess 패치가 다음 단계다. 각 load-finished에서 실제 페이지 값을
  `GATE5_LANGUAGE_PROBE requested=... actual=...`로 한 번 기록한다.
- 터치 강조의 inset box-shadow를 제거해 바깥 1px outline 한 겹만 남겼다.
  10% cyan 배경 반응은 유지한다. block link/`role=button` 부모가 실제 클릭한
  자식보다 3배 이상 크고 4096px²를 넘으면 내부 시각 영역을 강조한다.
- b94 로그에서 free RAM 약 695MB일 때 `touch resume` 2ms 뒤 soft governor가
  다시 suspend해 실제 release/click 전에 페이지를 멈추는 반복이 확인됐다.
  650MB hard guard는 그대로 두고, touch-down 또는 물리 키 입력 뒤 soft
  suspend만 1.5초 유예한다. 입력 중에는 각 키가 유예를 갱신한다.
- 실제 작성 페이지에서 free RAM 644MB로 hard guard가 발동해 WebProcess를
  종료한 뒤 child window가 사라지고 검은 바탕만 남았다. 엔진 종료 상태를
  명시적으로 park하고 밝은 native 안내 화면과 `R` 재로드 경로를 유지한다.
  parked 상태에서는 governor/storm/memory 검사와 콘텐츠 입력이 죽은 엔진의
  상태 문구를 덮어쓰지 않는다. 자동 WebProcess 재생성 금지 원칙은 유지한다.
- Term49의 실제 UI를 다시 대조해 한/A 배지를 검은 글자+cyan 배경으로 맞추고,
  물리 modifier 상태가 활성일 때 green `↑`(Shift)와 `a`(Alt) 배지를 표시한다.
  Term49의 PTY/metamode 키 매핑은 웹 입력과 맞지 않아 이식하지 않는다.
- 모두 앱 단독 변경이며 WPE/JSC 라이브러리 재빌드는 필요 없다.

### b96 — active browsing 메모리 governor 완화

- 로딩 중 소프트 정지를 금지하고 load-finished 뒤 60초 grace를 둔다.
- soft suspend/resume 기준은 680/720MB, 터치·키 입력 grace는 15초다.
- 650MB hard guard는 유지한다. 즉 정상 browsing을 터치 직후 다시 멈추던
  문제만 줄였고 커널 사망 방어선을 제거하지 않았다.

### b97 — all-frame 편집기 입력·native IME preedit

- `assets/input-bridge.js`를 모든 프레임에 document-start 주입해 iframe,
  shadow DOM, contenteditable의 실제 selection에 한글/Backspace를 전달한다.
- native `WebKitInputMethodContext` preedit와 밑줄을 사용해 `ㄱ → 가 → 감`처럼
  조합 중인 글자를 즉시 표시한다.
- b97 실기기 로그에서 상대경로 `assets/input-bridge.js`가 `errno=2`로 빠진 것이
  발견됐고 b98에서 `/apps/<package>/native/assets/input-bridge.js` fallback을
  추가해 실제 설치 파일 존재까지 확인했다.

### b98 — 클릭 피드백·pinch zoom·WPE runtime tuning

- 클릭 피드백의 JS 160ms/native 180ms 이중 조기 제거를 없앴다. 실제
  `requestAnimationFrame` 두 번 뒤 450ms 유지하며 모든 iframe에 주입한다.
- 두 손가락 거리를 WebKit page zoom 50~300%로 매핑한다. 720x640 native surface는
  유지하므로 render downscale과 다르다. `pinch-zoom.txt=off`가 rollback이다.
- WPE 2.40.5를 Docker named volume에서 `-j8`로 증분 빌드했다. 성공 검증:
  `JIT_BINARY_VERIFY jit_strings=91 cloop_strings=0`, QNX cacheFlush `msync` 유지,
  `WPE_2405_JIT_BUILD_OK`, `WPE_2405_JIT_EXPORT_OK`.
- 새 WPE/app 노브:
  - `max-connections-per-host.txt=1..32` (기본 6)
  - `max-connections-total.txt=8..128` (기본 17)
  - `memory-resource-cache-mb.txt=0..128` (파일 없음은 upstream auto, 0은 정확히 0)
  - `network-trace.txt=on|off` (기본 off, queue/DNS/TCP/TLS/total을 RAM child log에 기록)
  - `webkit-ipc-trace.txt=on|off` (기본 off, 켜도 RAM stderr만 사용)
- `cache-model=0`의 정확한 원본 동작을 재확인했다. 디스크 NetworkCache는 0이지만
  WebCore 메모리 캐시는 RAM 크기에 따라 자동 할당된다. 따라서 b98 메모리 노브는
  `auto/정확한 MB/0`을 구분하며 디스크 캐시와 독립적으로 동작한다.
- 첫 기기 A/B 값은 per-host 8, total 32, memory cache 32MB, 두 trace off다.
- b98 설치: `1.0.0.98`, PPS `progress::100 result::success`; 설치 뒤 BootTime 변화와
  자동 앱 실행은 없었다.

### b99 — 정상 경로 WPE/JSC 로그 정리

- 확대하지 않은 b98 Q20 네이버 실행을 다시 측정했다. FCP 6.304초,
  loadEvent 15.142초, resource span 14.962초, 리소스 비활성 gap 8.852초(59%),
  netBusy 6.110초였다. 확대가 없어도 느리다는 사용자 체감과 일치하며 남은
  스켈레톤 병목은 여전히 네트워크보다 JS·레이아웃 공백이 크다. 단일 실행이므로
  연결 8/32 또는 RAM cache 32MB의 성능 이점으로 판정하지 않는다.
- b98의 `webkit-ipc-trace=off`는 `bb10IPCTrace` 하나만 막았고 UIProcess의
  `WebPageProxy`, `WebKitWebContext`, `WebKitWebView`, `WPEView`,
  `WebProcessPool`, `WebsiteDataManager`, `AuxiliaryProcessProxy`,
  `ProcessLauncher`, `ProcessLauncherGLib` 9개 함수가 shared `debug.log`를 직접
  열고 있었다. b99는 9개를 모두 기본 OFF·stderr-only 진단 게이트로 바꿨다.
- WebProcess/NetworkProcess의 정상 주기 출력도 기본 OFF다: wrapper 전체 환경/JSC
  상태, memoryFootprint, 정상 texGL allocation, upload-drain, texture budget,
  tile-coalesce 통계, network/memory-cache 설정, backend frame/pacing 성공 trace.
  실제 exec/rlimit/EGL/Screen/GL/texture-upload 실패는 계속 기록한다.
- WPE 2.40.5와 BB10 Screen backend를 named volume만 사용해 `-j8`로 재빌드했다.
  `WPE_QUIET_LOGGING_PATCH_OK direct_trace_gates=9 flash_paths=0`,
  `JIT_BINARY_VERIFY jit_strings=91 cloop_strings=0`,
  `CACHEFLUSH_SOURCE_VERIFY qnx_msync=present`, `WPE_2405_JIT_BUILD_OK`를 확인했다.
  패키징된 DSO에서 shared `debug.log` 문자열은 없고
  `BB10_WPE_DIAGNOSTIC_TRACE` 게이트는 존재한다.
- b99 quiet runtime은 이후 b100 BAR에 그대로 포함됐다. 설치 전 반드시 app,
  WPEWebProcess, WPENetworkProcess가 모두 종료됐는지 확인한다.

### b100 — 범용 네이티브 콘텐츠 필터·초기 DOM 비용 제거·한/A 복구 (`c382a04`)

- 실제 패키징된 WPE 2.40.5 DSO에서 다음 공개 심볼을 확인한 뒤 앱에서 동적
  해석한다: `webkit_user_content_filter_store_*`,
  `webkit_user_content_manager_add_filter`, `webkit_user_content_filter_unref`.
- `assets/content-blocker.json`은 Naver 전용 DOM 조작이 아니라 광고망·분석망과
  보수적인 third-party ad/tracker URL을 요청 전 차단하는 범용 규칙이다.
- `content-filter.txt=off`가 즉시 rollback이다. 기본은 on이다.
- 첫 실행만 JSON을 `data/content-filters`에 컴파일해 저장하고, 다음 실행부터는
  `bb10browser-general-v1` compiled filter를 읽는다. 지속적인 HTTP 디스크 캐시는
  여전히 0이며, 필터 저장은 버전당 한 번만 발생한다.
- AdGuard/EasyList 원문 문법을 WPE가 직접 읽는 것은 아니다. 대형 목록을 쓰려면
  호스트 빌드 시 WebKit content-blocker JSON으로 변환해야 한다. 현재는 시작 비용과
  오탐을 제한한 내장 범용 규칙부터 적용한다.
- 모든 DOM 자손에 강제 폰트를 매기던 selector를 제거했다. 글꼴은 `html/body`와
  폼 컨트롤에서 상속시키며, font preload MutationObserver는 최대 3초 뒤 종료한다.
- commit-time `tveta` 등 사이트별 iframe 제거 코드는 삭제했다. 차단은 네트워크
  필터 한 경로로 통일한다.
- 한/A badge가 비었던 원인은 Malgun Gothic 경로가 `/usr/fonts/...`로 잘못돼
  있었기 때문이다. Term49와 같은 U+D55C 직접 렌더링을 유지하면서 실제 BB10
  경로 `/base/usr/fonts/font_repository/monotype/malgun.ttf`로 고쳤다.
- BAR manifest에서 `native/assets/content-blocker.json`과 version `1.0.0.100`을
  확인했다.

## 4. 현재 기기 설정값

경로:

```text
/accounts/1000/shared/misc/BB10browser/
```

| 파일 | 값 | 의미/상태 |
|---|---:|---|
| `start-url.txt` | `https://m.naver.com/` | 현재 기본/기기 시작 페이지 |
| `render-downscale.txt` | `100` | 네이티브 1:1 렌더 |
| `device-scale-factor.txt` | `1` | CSS/device scale 1 |
| `nicosia-painting-threads.txt` | `1` | painting worker 1 |
| `zoom-level.txt` | `150` | Q20/Q5 요청 배율; 렌더 surface는 720x640 유지 |
| `scroll-invert.txt` | `off` | 자연스러운 손가락 방향 |
| `upload-band-kb.txt` | `512` | 현재 공격적 업로드 밴드 |
| `upload-budget.txt` | `67108864` | 64MB마다 업로드 glFinish drain |
| `gpu-fence.txt` | `4` | 매 4번째 frame complete에서 glFinish |
| `texture-budget-mb.txt` | `160` | GL texture 생존 예산 |
| `jsc-jit.txt` | `dfg` | baseline+DFG 허용 |
| `jsc-ram.txt` | `512` | JSC RAM cap 512MB |
| `nettle-mode.txt` | `legacy` | Q20 실측상 더 빠른 Nettle 자동/legacy 경로 |
| `nettle-benchmark.txt` | `off` | 완료된 앱 내 AES/SHA 진단 비활성 |
| `tile-coalesce.txt` | `on` | 중복 tile update 합치기 |
| `active-frame-ms.txt` | `16` | 터치/스크롤 활성 구간 약 60fps |
| `loading-frame-ms.txt` | `33` | 로딩 구간 약 30fps |
| `all-frame-ms.txt` | `off` | 유휴까지 60fps로 강제하지 않음 |
| `min-frame-ms.txt` | `33` | startup frame 하한 33ms |
| `cache-model.txt` | `0` | remote resource cache off |
| `page-cache.txt` | `on` | b112 back/forward page cache 활성 |
| `ua.txt` | 파일 없음 | 코드 기본 Android 10 / Chrome 120 범용 UA |
| `document-start-fast-policy.txt` | `on` | b91 조기 Malgun/animation/font-preload 정책 |
| `loading-cover-poll-ms.txt` | `500` | FCP probe IPC를 초당 2회로 제한 |
| `preconnect.txt` | `off` | 사이트 전용 preconnect 비활성 |
| `dns-prefetch.txt` | `off` | 사이트 전용 DNS 목록 비활성 |
| `content-filter.txt` | `on` | b100 범용 요청 전 광고·분석 차단 |
| `webfont-block.txt` | `on` | b112 알려진 텍스트 웹폰트만 요청 전 차단 |
| `jsc-regexp-jit.txt` | `off` | b92 첫 실행은 RegExp JIT 비활성 |
| `jsc-concurrent-jit.txt` | `on` | 단일 A/B에서 채택한 concurrent compile |
| `jsc-baseline-threshold.txt` | `default` | b92 첫 실행은 upstream threshold 유지 |
| `jsc-dfg-threshold.txt` | `default` | b92 첫 실행은 upstream threshold 유지 |
| `jsc-jit-scale.txt` | `100` | upstream JIT threshold; 75 A/B 이득 없음 |
| `max-connections-per-host.txt` | `8` | b112 Soup3 생성 시점에 적용하는 호스트별 상한 |
| `max-connections-total.txt` | `32` | b112 Soup3 생성 시점에 적용하는 전체 상한 |
| `memory-resource-cache-mb.txt` | `64` | 디스크 0 유지, WebCore RAM 캐시 정확히 64MB |
| `network-trace.txt` | `off` | 평상시 native request timing 로그 비활성 |
| `webkit-ipc-trace.txt` | `off` | 시작 IPC trace 비활성; on도 RAM stderr만 사용 |
| `pinch-zoom.txt` | `on` | 두 손가락 WebKit page zoom 활성 |
| `touch-highlight.txt` | `on` | all-frame 클릭 피드백 활성 |
| `language.txt` | `ko-KR` | 선호 언어·navigator language 한국어 |

현재 b118 작업 트리의 코드 기본 시작 URL도 `https://m.naver.com/`이다. shared
또는 sandbox의 `start-url.txt`가 있으면 계속 코드 기본값보다 우선한다. 아래 b117
Google 기본 시작 페이지 항목은 당시 빌드·설치 이력으로 보존한다.

b89~b93에서 추가된 노브의 코드 기본값은 다음과 같다.

| 파일 | 기본값 | 의미 |
|---|---:|---|
| `jsc-compile-report.txt` | `off` | baseline/DFG 컴파일 시간 진단 |
| `jsc-jit-scale.txt` | `100` | JIT 승격 임계 정책 비율; 첫 A/B 후보는 75 |
| `dns-prefetch.txt` | `off` | `naver`일 때 Naver/Pstatic DNS 사전 조회 |
| `nettle-mode.txt` | `armv7-neon` | QNX에서 ARMv7/NEON crypto dispatch 강제 |
| `nettle-benchmark.txt` | `off` | 앱 시작 전 현재 Nettle profile AES/SHA-256 진단 |
| `document-start-fast-policy.txt` | `on` | parser 시작 전 시스템 글꼴/animation/font preload 정책 |
| `loading-cover-poll-ms.txt` | `500` | FCP cover 확인 주기(100~2000ms) |
| `preconnect.txt` | `off` | `naver`일 때 Pstatic 핵심 2호스트 TCP/TLS 사전 연결 힌트 |
| `jsc-regexp-jit.txt` | `off` | RegExp JIT 독립 A/B |
| `jsc-concurrent-jit.txt` | `off` | Concurrent JIT 독립 A/B |
| `jsc-baseline-threshold.txt` | `default` | Baseline warm-up pre-scale threshold |
| `jsc-dfg-threshold.txt` | `default` | DFG warm-up 계열 pre-scale threshold |
| `hangul-input.txt` | `on` | Shift+Space 두벌식 입력 및 네이티브 한/A 표시 |
| `touch-highlight.txt` | `on` | 실제 DOM 터치 대상 outline 피드백 |
| `language.txt` | `ko-KR` | GLib/WebKit 선호 언어 및 `navigator.language(s)` |
| `active-frame-ms.txt` | `16` | 터치/스크롤 활성 구간 약 60fps |
| `loading-frame-ms.txt` | `33` | 로딩 구간 약 30fps |
| `all-frame-ms.txt` | `off` | 전 구간 frame interval 강제 override |

b90 A/B 완료 후 Q20은 `nettle-mode.txt=legacy`,
`nettle-benchmark.txt=off`로 복구했다. 현재 소스 기본값은 여전히
`armv7-neon`이며 b93도 해당 Nettle 기본값은 변경하지 않는다.

동적 페이싱의 b93 코드 기본값은 load 33ms, active 16ms, idle 100ms,
deep-idle 500ms다. `all-frame-ms.txt`가 유효하면 네 구간 모두 그 값으로 바뀐다.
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
| 리소스 비활성 gap | 11,582ms |
| network busy | 7,037ms |
| DOMContentLoaded | 13,968ms |
| loadEvent | 18,722ms |

판독:

- 전체의 약 62%는 Resource Timing상 요청이 진행되지 않은 구간이다.
  이것은 CPU 사용시간을 직접 측정한 값이 아니며 JS 실행뿐 아니라 파싱,
  style/layout/paint, GC, 타이머, 요청 의존성, IPC/스케줄러 대기가 모두 섞인다.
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
| 리소스 비활성 gap | 11,582ms | 10,341ms | 1,241ms 개선 |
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

b112는 document-start Malgun 정책과 별도로 WebKit native resource filter를
사용한다. 모든 font를 막던 v1 규칙은 폐기했고 Pretendard, Nanum, Noto Sans,
Spoqa, Roboto, Open Sans, Apple SD Gothic 및 Naver `/webfont` 텍스트 경로만
차단한다. icon/fontawesome/material/glyph font는 이름이 일치하지 않으므로
기본적으로 통과한다. `webfont-block.txt=off`가 즉시 rollback이다.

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

### Nettle만 재빌드하는 경우

WebKit 소스나 바이너리는 재빌드하지 않는다. 아래 스크립트도 Docker named
volume 두 개만 사용하고 host bind mount는 사용하지 않는다.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass `
  -File C:\bb10dev\BB10Browser\tools\wpe\Run-WPENettleQNXNeonBuildNoBind.ps1
```

성공 문자열:

```text
NETTLE_QNX_NEON_BUILD_OK
NETTLE_BENCHMARK_BUILD_OK
NETTLE_QNX_NEON_EXPORT_OK
NETTLE_BENCHMARK_EXPORT_OK
```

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

## 9. 문서 정책

### b106 — 한국어 로그인 locale·수동 복구·600MB 하드 가드

- `language.txt=ko-KR`일 때 네이버 로그인 첫 문서가 locale을 비우거나 영어로
  지정하면 top-frame document-start에서 `locale=ko_KR`로 한 번만 교정한다.
  로그인 폼 제출 뒤에는 session marker로 재작성하지 않는다.
- WebProcess 주차 상태에서 물리 `R`을 generic key-drop보다 먼저 처리해 실제
  `webkit_web_view_reload()` 재시작 경로로 보낸다. 상단 reload 터치도 유지한다.
- 메모리 하드 가드 기본값과 설정 최솟값을 650MB에서 600MB로 낮춘다. 600MB
  절대 바닥과 burst-drop 감지는 계속 유지해 가드를 제거하지 않는다.
- 모두 앱-only 변경이며 WPE/JSC 라이브러리 재빌드는 필요 없다.

### b112 — native fast profile·Soup3 construct-time connection limits

- 코드 기본값을 `content-filter=on`, `webfont-block=on`으로 바꿨다. shared
  knob가 있으면 계속 우선하므로 두 기능은 독립적으로 즉시 되돌릴 수 있다.
- webfont filter identifier를 `bb10browser-webfont-v2`로 올려 과거 all-font
  compiled store를 재사용하지 않는다. v2는 알려진 텍스트 폰트 URL만 막고
  icon font는 보존한다.
- 실기기 설정 기준은 `network-trace=off`, `memory-resource-cache=64MB`,
  `page-cache=on`, `max-connections=8/32`, disk cache off다.
- Soup3의 `max-conns`/`max-conns-per-host`는 construct-only property다. b108이
  패치 스크립트만 수정하고 WPE DSO를 재링크하지 않아 런타임 경고가 남았다.
  b112 preflight는 기존 named-volume에서 `ninja -n WebKit`이 443개 작업을
  요구하는 것을 확인하고 exit 31로 중단했으며 수정 소스를 원복했다. 따라서
  b112 BAR는 기존 WPE runtime을 재사용하고, connection fix는 아직 미적용이다.

### b113 — Soup3 connection limits WPE 재링크

- 실행 중인 WPE 2.44.4 `bb10browser-2444-bootstrap`은 전용 `2444-*` volume을
  사용하므로 그대로 유지했다. 2.40.5는 별도 container
  `bb10browser-wpe-2405-soup3-maxconns`와 `bb10browser-workspace`,
  `bb10-gcc9-work` named volume만 사용했다. bind mount는 사용하지 않았다.
- 사용자 지시에 따라 동시 빌드 경합을 줄이기 위해 `-j4`로 실행했다.
- dry-run의 초기 443개 표시는 binding 생성 뒤 실제 7개 작업으로 축소됐다.
  `SoupNetworkSession.cpp`가 들어 있는 unified WebCore 객체 하나, WebKit resource
  객체, `libWPEWebKit-2.0`, injected bundle, Web/Network process만 재링크됐다.
- Soup3 construct-only `max-conns`/`max-conns-per-host`를
  `soup_session_new_with_options()` 생성 인자로 전달한다. b112의 생성 후
  `g_object_set()` 경고 경로는 새 DSO에서 제거됐다.
- runtime 검증:
  - SHA-256 `be5bfbcdbbd8d2f79c7fc72006ad5034f39e18a1a4d68a629eae92b23e184280`
  - Soup3 + nghttp2 HTTP/2 유지
  - Baseline + DFG JIT, FTL off 유지
  - ARMv7 Thumb-2/NEON 유지
  - 단일 physical WebKit DSO, `/workspace` dynamic path 없음

### b114 — 보존용 Soup rollback BAR (`b12edc9`, 미설치)

- b113 첫 실행에서 페이지가 넘어가지 않자 Soup3 connection-limit 생성 인자를
  원인으로 성급히 되돌린 BAR다. 이후 스레드/ELF 분석에서 이 판단은 철회됐다.
- 혹시 모를 복귀용으로 Windows에 `archive-b114-rollback.bar`를 보존했다.
- SHA-256은
  `076dc26991c07c2bb4d5818db85dbfadaf33dcff23b0bfaa165c003f719cfe80`다.
- 기기에 설치하지 않았다.

### b115 — QNX GLib posix_spawn 활성화 (`36ed681`, `eef6fb5`)

- b113 교착 시 UI process는 살아 있고 NetworkProcess도 idle 상태였지만
  WebProcess가 생성되지 않았다. UI thread 1과 9가 서로 소유한 두 QNX loader
  mutex를 기다리고 있었고, child stdout/stderr 파일만 열린 상태였다.
- WebKit의 `GSubprocess` 호출 조건은 GLib의 빠른 `posix_spawn()` 경로를 만족했다.
  그러나 기존 QNX GLib는 `spawn.h`의 오래된 partition extension이 GCC 9에서
  깨져 Meson probe가 실패했고, 결과적으로 멀티스레드 UI process에서
  `fork()` fallback을 사용했다. 재링크 타이밍이 이 잠재 lock inversion을
  드러낸 것으로 판정한다.
- `gspawn.c`에서 `spawn.h`를 포함할 때만 `__EXT_QNX`를 숨겨 표준 POSIX 선언을
  사용하고, QNX 빌드의 `HAVE_POSIX_SPAWN=1`을 명시했다.
- 실제 산출물은 `config.h`, ELF `UND posix_spawn*`, `R_ARM_JUMP_SLOT`을 모두
  검사한다. 설정만 켜지고 코드가 빠진 산출물은 실패 처리한다.
- GLib 2.74.7만 `-j4`로 다시 빌드했다. WebKit/JSC는 재빌드하지 않았으며,
  b113 unstripped WebKit DSO SHA-256
  `be5bfbcdbbd8d2f79c7fc72006ad5034f39e18a1a4d68a629eae92b23e184280`을
  그대로 보존했다.
- 새 `libglib-2.0.so.0` SHA-256은
  `f718f24527e2813cfed9670e9e4140a0fc09784def775cfc5fd34cd8ac695ca1`다.
- 2.40.5 named volume만 사용했고, 2.44.4 컨테이너
  `bb10browser-2444-bootstrap`은 중단하지 않았다.
- Q20 `BLACKBERRY-2DEB`에 설치했으며 PPS에서
  `actual_app_version::1.0.0.115`, `progress::100`, `result::success`를 확인했다.
  첫 실행은 WebProcess/NetworkProcess 생성, 네이버 load-finished와 약 5.82초
  FCP까지 통과했다. 사용자가 앱을 닫자 메인/자식 프로세스가 모두 사라졌고
  `NAVIGATOR_EXIT_RECEIVED → GATE9_EXIT_QUIESCE → shutdown start`가 확인됐다.

### b116 — QNX Screen compositor 화면 확대경 (`f59e83d`)

- b98 핀치는 손가락 이동 중 33ms마다 `webkit_web_view_set_zoom_level()`을
  호출했다. 실기기에서 150→127→50%로 급변하며 전체 레이아웃·페인트·타일
  업로드를 반복해 멈춘 것처럼 느려졌다.
- WebKit 페이지 줌은 기기 설정값 150%로 고정하고, 핀치는 이미 그려진 720x640
  버퍼의 `SCREEN_PROPERTY_SOURCE_POSITION/SOURCE_SIZE`만 변경한다.
- 화면 확대 범위는 100~300%다. 두 손가락 중심을 anchor로 유지하며 확대 후
  클릭·스크롤 좌표를 source rectangle로 역변환한다.
- foreign WPE window의 size/buffer geometry를 확인해 최대 4개를 추적하고,
  페이지/renderer 창이 새로 생기면 현재 crop을 다시 적용한다.
- 앱-only 빌드이며 b115 WebKit/GLib 해시는 그대로다. Q20에 설치했으며 PPS에서
  `actual_app_version::1.0.0.116`, `progress::100`, `result::success`를 확인했다.
  실기기 핀치 동작 검증은 사용자 실행 후 진행한다.

### b117 — Google 기본 시작 페이지 (`5a8e5fd`)

- 코드 기본 시작 URL을 `https://m.naver.com/`에서
  `https://www.google.com/`으로 변경했다.
- shared 또는 sandbox의 `start-url.txt`가 있으면 기존처럼 그 명시적 설정이
  기본값보다 우선한다. Naver 로그인·호환 경로는 변경하지 않았다.
- 앱-only 빌드이며 b115 WebKit/GLib 및 b116 backend를 그대로 재사용했다.
- Windows에서 `package-debug`에 성공했고 manifest의
  `Package-Version/Application-Version=1.0.0.117`, 실행 ELF의 `BB10 b117`과
  Google URL 문자열을 확인했다.
- BAR 크기는 42,548,304 bytes, SHA-256은
  `b0535174bc6c866da2d777279dc04fcebb90502c58eb32362df3aa99574c7d2e`다.
- Q20 `BLACKBERRY-2DEB`에 설치했으며 PPS에서
  `actual_app_version::1.0.0.117`, `progress::100`, `result::success`를 확인했다.
  설치 후 BootTime은 `Jul 12 22:51:27 KST 2026`으로 유지됐고 앱은 실행하지 않았다.
- 설치 직후 shared `start-url.txt`에 남아 있던 Naver 값이 코드 기본값을
  덮는 것을 확인해 `https://www.google.com/`으로 교체하고 다시 읽어 검증했다.

`docs/`에는 이 canonical handoff 하나만 둔다. 완료된 gate·실패 인계·재개
프롬프트는 코드와 git history로 충분하므로 삭제한다. 저수준 변경 근거가 다시
필요하면 관련 커밋과 `tools/jsc`, `tools/wpe` 스크립트를 직접 확인한다.
