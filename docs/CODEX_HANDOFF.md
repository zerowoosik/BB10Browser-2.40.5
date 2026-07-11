# BB10Browser — Codex 인계 문서 (2026-07-11 기준, b81 설치)

> **최신 상태:** b82~b88 변경과 2026-07-11 실기기 검증은
> `docs/CODEX_HANDOFF_B88_20260711.md`를 먼저 읽는다. 이 문서는 전체 지뢰
> 지도·폴더 지도·기본 런북을 보존하는 기반 문서다.

이 문서 하나로 프로젝트를 이어받아 작업할 수 있도록 작성됨. 아래 내용은 전부
실측·로그로 검증된 사실이며, "지뢰 지도" 섹션의 금지사항은 위반 시 **폰이
하드 리셋**되므로 절대 어기지 말 것.

## 최신 상태 — b81 (2026-07-11 05:11 KST)

- b79 프리폴트의 핵심 결함을 확인했다. BAR에는 62,035,504바이트짜리
  `libWPEWebKit-1.0.so.3`, `.so.3.20.7`, `.so`가 symlink가 아닌 서로 다른
  실파일로 세 벌 들어 있었고, 프리폴트는 `.so.3.20.7`을 읽지만 앱과 두
  WebKit 자식 프로세스는 SONAME `.so.3`을 실제로 매핑했다. 따라서 시작 때
  62MB를 읽고도 실제 실행 inode는 다시 demand-page 되었으며, 사용하지 않는
  두 복사본이 설치본과 BAR를 키웠다.
- b81 (`ffe990c`)은 런타임 번들에 SONAME `.so.3` 한 벌만 남기고 프리폴트도
  동일 파일을 읽는다. symlink는 Docker bind mount→Windows staging→BB10 BAR
  경로에서 보존이 검증되지 않아 사용하지 않았다. 캐시·JIT·해상도·fence는
  바꾸지 않아 이번 실험 변수를 이 결함 하나로 고정했다.
- Windows 번들 검증: `BB10_WPE_SINGLE_WEBKIT_DSO_OK`; DSO SONAME과
  `WPEWebProcess.bin`, `WPENetworkProcess.bin`, injected bundle의 DT_NEEDED가
  모두 `libWPEWebKit-1.0.so.3`. BAR 내부에도 그 이름 한 개만 존재한다.
- b81 BAR: 64,474,121바이트, SHA-256
  `09f411278011c62943eb0d62b7e43920a8943964b33b62ee8615b28e9335df4c`.
  b80 BAR 113,882,422바이트보다 약 49.4MB 작고, 설치 후에는 중복 실파일
  약 124MB가 제거된다.
- Q20 `BLACKBERRY-2DEB`에 설치 완료:
  `actual_app_version::1.0.0.81`, `progress::100`, `result::success`.
  설치 전 BerryBrowser를 사용자가 정상 종료했고, 설치 후 BootTime은
  `Jul 11 03:46:32 KST 2026`로 유지됐다. b81은 자동 실행하지 않았다.
- 다음 단계는 사용자가 Q20을 직접 재부팅하고 3분 이상 기다린 뒤 b81을 전면
  실행하는 것이다. 첫 로그에서 `version=b81`과
  `GATE0_PREFAULT ... webkit=libWPEWebKit-1.0.so.3`을 확인한다. b81이 같은
  조건에서 살아남기 전에는 cache/JIT/render 변수를 섞지 않는다.

## 직전 상태 — b80 (2026-07-11 03:40 KST)

- Q5 `BLACKBERRY-2EE9`에서도 b79 실행 직후 실제 커널 리셋 재현. 보존
  kring의 PC는 `vm_pageio@301`, 주소공간/실행 스레드는 `screen`, 스택에는
  `touch_display.360452`. `system.info`는 먼저 `0x100 kernel`, 4초 뒤
  `0x505 hard reset following soft reset`을 기록했다. Q20 개체만의 eMMC
  노화보다 플랫폼 공통 페이지-I/O 레이스가 우선 가설이다.
- 직접 발동 조건도 확인됨: 앱 메인 루프가 `bps_get_event(...,0)`로 busy-spin하며
  매 반복마다 `eglQuerySurface` 2회와 native `bbutil_swap()`을 수행했다. WPE
  child window의 자체 페이싱과 무관하게 Screen 서버를 계속 두드리던 경로다.
- b80 (`3adcbce`) 수정: native overlay는 visible status가 바뀔 때만 swap,
  첫 BPS 대기는 16ms/큐 drain은 최대 32개, surface query는 생성·복귀 때만.
  deep-idle 500ms를 backend가 실제 수용하도록 상한을 600으로 통일했다.
- 동적 페이싱은 per-PID `/dev/shmem/bb10browser-pacing-*.txt`와
  `BB10_WPE_PACING_FILE`로 이동. backend의 `backend-trace.log` 플래시 직접
  쓰기는 제거하고 b78 RAM child stderr만 유지했다.
- 공유 로그 폴더가 root umask 때문에 2755가 되어 `debug.log`가 사라진 문제를
  수정. 설치 스크립트가 `root:1000_shared`, mode 2775로 정규화하며, 앱도
  shared open 실패 시 appdata `data/logs/debug.log`를 단일 buffered fallback으로
  사용한다. debug.log는 사용자 결정대로 flash에 유지(32KB/최대 5초 flush).
- Windows 빌드 검증: `BB10_WPE_BACKEND_RAM_PACING_OK`, backend build/package
  SHA-256 일치. Q5 설치 결과 `actual_app_version::1.0.0.80`, `progress::100`,
  `result::success`. 설치 후 BootTime은 `Jul 10 17:37:56 GMT 2026`로 유지됐고
  앱은 자동 실행하지 않았다.
- 다음 단계는 사용자가 b80을 전면 실행하는 것. 첫 실행 후 shared `debug.log`에서
  `version=b80`, `GATE9_FRAME_CAP ... pacing_file=/dev/shmem/...`,
  `GATE9_PACING ... transport=ram`, `GATE9_NATIVE_OVERLAY loops/swaps/skipped`를
  확인한다. 재부팅은 Codex가 요청·실행하지 말고 반드시 사용자가 직접 한다.

## 0. 프로젝트 목표와 절대 제약

- 목표: WPE WebKit 2.40.5 브라우저를 BlackBerry Classic(Q20, QNX 기반 BB10
  10.3.3, MSM8960 / Adreno 225 / 2GB RAM / 720x720 물리키보드 폰)에 포팅.
- 성공 기준: ① **폰이 절대 죽지 않을 것** (앱 크래시는 허용, 폰 리셋은 불가
  — 최우선), ② m.naver.com이 JS까지 완전 동작 (코스피 지수 표시까지 —
  **b73에서 최초 달성됨**), ③ 일반 브라우저급 체감 속도 (미달성, 진행 중).
- 제약: 타인의 앱/라이브러리 코드 사용 금지. 같은 폰에서 도는
  BerryBrowserWPE(sw7ft, 2.42.5)는 **행동 관찰용 벤치마크로만** 사용
  (환경변수·동작 비교 OK, 코드 복사 금지).
- 빌드 버전 규칙: 코드 변경마다 `bar-descriptor.xml`의 buildId +1,
  `main.c`의 `APP_VERSION "bNN"` 동기화 (툴바에 표시됨).
- Q5 기기도 테스트 예정: Q20과 동일 SoC/GPU/해상도/RAM이라 BAR 그대로 설치
  가능. 유일 차이는 트랙패드 없음.

## 1. 저장소·폴더 지도

### Mac (개발 주체)
```
/Users/zerowoo6/blackberry/dev/BB10Browser/   ← 메인 git 저장소 (main 브랜치)
├── main.c                    앱 셸 전체 (단일 파일, ~5500줄)
├── bar-descriptor.xml        buildId 관리
├── Makefile                  package-wpe-smoke 타깃이 BAR 생성 (Windows에서 실행)
├── tools/wpe/*.sh            WebKit/deps 패치·빌드 스크립트 (핵심 자산!)
│   ├── wpe-2405-memfootprint-rebuild.sh   lib 증분 재빌드 파이프라인 (패치 일괄 적용)
│   ├── wpe-webkit-qnx-*-patch.sh          WebKit 소스 패치들 (아래 지뢰 지도 참조)
│   ├── wpe-neon-deps-rebuild.sh           pixman/libjpeg-turbo NEON 재빌드
│   ├── wpe-runtime-bundle.sh              런타임 번들 생성 (WPE_BUNDLE_ROOT 필수!)
│   ├── wpe-bb10-backend-skeleton.c        자작 WPE 백엔드 (페이싱·펜스)
│   ├── wpe-process-env-wrapper.c          자식 프로세스 래퍼 (bundle.sh에 사본 내장!)
│   └── fix-libz-needed.py                 재링크마다 필요한 libz NEEDED 교정
├── docs/CODEX_HANDOFF.md     ← 이 문서
└── branch wpe-2.42.5-backport  2.42.5 백포트 (미완, 보존만, 명시 요청시만 재개)
```

### Windows 빌드 노드 (WOOSIK@192.168.0.9, 외부에서는 Tailscale 100.120.185.56)
```
C:\bb10dev\BB10Browser\        git 작업트리 (Mac에서 push win으로 동기화)
│   └── BB10Browser-Device-Debug.bar   최종 산출물 (make.exe package-wpe-smoke)
C:\bb10dev\bb10ssh\            putty(PLINK/PSCP) + 디바이스 ssh 키 (private.ppk)
C:\bbndk_api\                  BB10 NDK (앱 컴파일용 QNX 6.x 툴체인 + blackberry-deploy)
Docker named volumes (bind mount 금지 — 느림):
  bb10browser-workspace        WebKit 2.40.5 소스 + 빌드 (.bb10-build/wpewebkit, wpe-gcc9, wpe-deps)
  bb10-gcc9-work               GCC9 QNX8 크로스 툴체인 (/work/tgxbb10-gcc9)
  bb10browser-workspace-2425-codex   2.42.5 트랙 (동결)
이미지: bb10browser-jsc-host:22.04-glib-tools
```

### 디바이스 (BlackBerry Classic, USB 링크 169.254.0.1)
```
/accounts/1000/shared/misc/BB10browser/   설정 파일 + debug.log (앱이 읽는 노브들)
/accounts/1000/appdata/com.example.BB10Browser.testDev_BB10Browsera00de158/
  └── data/logs/wpe-child-0-*.stderr.log  웹프로세스 로그 (GL 계측·콘솔·백엔드 트레이스)
/apps/com.example.BB10Browser.testDev_.../native/   설치된 앱 (lib/, libexec/)
/var/android/                  BAR 업로드 위치
```

## 2. 빌드·설치 런북

```bash
# 0) Mac에서 커밋 후 Windows로 (LAN):
git push win main        # 리모트 win = WOOSIK@192.168.0.9:C:/bb10dev/BB10Browser
# 외부(Tailscale)에서는 push가 인용부호 문제로 실패 → bundle 우회:
git bundle create /tmp/x.bundle <last>..main && scp → ssh 'git pull C:\bb10dev\x.bundle main'

# 1) lib(WebKit) 변경 시 — 증분 재빌드 (패치 적용→ninja→relink→libz 자동교정):
docker run --rm -v bb10-gcc9-work:/work -v bb10browser-workspace:/workspace \
  -v C:\bb10dev\BB10Browser:/host-project -v C:\bbndk_api:/bbndk_api \
  bb10browser-jsc-host:22.04-glib-tools bash /host-project/tools/wpe/wpe-2405-memfootprint-rebuild.sh
# ⚠ ARMv7Assembler.h 등 JSC 헤더 변경 시 ~200 TU 재컴파일(30-60분).
#   빌드 잠금 주의: bb10browser-workspace 볼륨에 동시 빌드 금지 (CMake 락 충돌).

# 2) deps(pixman/jpeg) 변경 시:
... bash /host-project/tools/wpe/wpe-neon-deps-rebuild.sh

# 3) 백엔드 스켈레톤 변경 시:
... bash /host-project/tools/wpe/wpe-bb10-backend-build-probe.sh

# 4) 번들 (반드시 WPE_BUNDLE_ROOT를 host-project로! 기본값은 볼륨이라 BAR에 안 들어감):
docker run --rm -e WPE_BUNDLE_ROOT=/host-project/.bb10-build/wpe-runtime/qnx-arm-wpe-smoke ... wpe-runtime-bundle.sh

# 5) BAR (Windows cmd):
set QNX_HOST=C:\bbndk_api\host_10_3_1_12\win32\x86&& set QNX_TARGET=C:\bbndk_api\target_10_3_1_995\qnx6&& \
cd /d C:\bb10dev\BB10Browser&& make.exe package-wpe-smoke

# 6) 설치 (디바이스, 반드시 앱이 실행 중이 아님을 확인 후):
PSCP로 /var/android/에 업로드 후:
. /base/scripts/sudtools.sh; sud_install_package_2 -T 150 /var/android/BB10Browser-Device-Debug.bar
# ⚠ 루팅롬 규칙: 부팅 5분 후부터 설치 가능. 개발자모드 필요 (워치독 리셋마다 풀릴 수 있음
#   → failure 881 "no debug token" → 사용자에게 개발자모드 재활성화 요청. 디버그 토큰은 원래 없음).
# ⚠ 실행 중이면 slay/msg::stop으로 끄지 말고 사용자가 재부팅한 뒤 설치한다.
#   이미 재부팅했고 관련 프로세스가 없다면 설치 뒤 추가 재부팅은 필요 없다.

# 7) 실행:
# 전면(화면 표시, 아이콘 탭과 동일): blackberry-deploy.bat -launchApp 169.254.0.1 -password asdf -package-fullname com.example.BB10Browser.testDev_BB10Browsera00de158
# 백그라운드(화면 비표시 — 표시경로 검증 불가!): print "msg::start\ndat::..." > /pps/services/launcher/control
# 원격 재부팅: shutdown -b (사용자 사전 승인 필수!)
```

## 3. 지뢰 지도 — 검증된 킬러와 수정 (절대 준수)

전부 실측으로 확정. 되돌리면 폰이 죽는다.

| # | 킬러 | 수정 | 위치 |
|---|---|---|---|
| 1 | 1MB 단일 텍스처 업로드 → 드라이버 행 | 128KB 밴드 분할 | chunked-upload-patch |
| 2 | 밴드당 glGetError 제거 → 폭주 | 밴드당 glGetError 유지 (우연이지만 하중지지) | audit-fixes Fix5B |
| 3 | GL_EXT_unpack_subimage → stride 손상 | QNX에서 강제 비활성 | nounpack-patch |
| 4 | 프레임당 업로드 합계 무제한 → 첫페인트 사망 | **1MB마다 glFinish 드레인 밸브** | upload-budget-patch (V2) |
| 5 | **JIT cacheFlush가 리눅스 syscall(svc 0x0, r7=0xf0002)을 QNX 커널에 발사** → 커널 트랩 → 하드리셋. b56~b66 내내 래퍼가 JIT를 몰래 꺼둬서 잠복해 있었음 | 페이지정렬 msync(MS_INVALIDATE_ICACHE) | **cacheflush-patch** |
| 6 | wpe-process-env-wrapper.c가 JSC_useJIT=false 하드코딩 → JIT 영구 차단 | setenv overwrite=0 (앱 설정 존중) | wrapper .c + bundle.sh 내장 사본 **양쪽** |
| 7 | **fence=1(매 프레임 glFinish) × 드레인 밸브 조합** → 첫페인트 7초 사망 (3연속 실측) | fence=3 고정 (gpu-fence.txt=3) | main.c 기본값 |
| 8 | 텍스처 **할당 직후** glFinish (V3 실험) → 첫페인트 사망 | **금지** — V3는 리버트됨. 할당 경로에 glFinish 넣지 말 것 | alloc-budget-patch(리버트 스크립트) |
| 9 | 물리키 전역 단축키(j=모드전환 등) → 재로드 폭주 | 모든 키를 웹뷰로 전달 | main.c b61 |
| 10 | 짧은 스크롤이 탭 클릭으로 오인 → 링크 오클릭 | 슬롭 20px + 350ms 시간 게이트 | main.c b68 |
| 11 | JSC_watchdog env → 앱 프로세스 스모크 VM에서 8초 후 타이머 발화 → 앱 세그폴트 | JSC_watchdog 설정 금지 | main.c b66 |
| 12 | EGL fence sync/타이머 쿼리 | **절대 추가 금지** (Chromium이 Adreno 2xx/3xx `EGL_KHR_wait_sync` 크래시와 timestamp-query 결함을 명시) | — |
| 13 | pixman NEON: 컴파일만으로는 안 됨 — 런타임 CPU 감지에 QNX 분기가 없어 영원히 비활성 | detect_cpu_features에 __QNXNTO__ 분기 하드코딩 | neon-deps-rebuild.sh 내장 패치 |
| 14 | libz NEEDED가 재링크마다 /workspace 절대경로로 박힘 → 디바이스 dlopen 실패 | fix-libz-needed.py (재빌드 스크립트가 자동 실행) | — |
| 15 | GL 세션 강제종료(slay/msg::stop) → 드라이버 오염 → 다음 세션 0x505 연발(화면 깨짐) | 세션 전환은 재부팅으로만. 앱에 오염 감지기 있음(스탠드다운) | main.c b59 |
| 16 | 부팅 직후(수 분 내) 앱 실행 → 사망 확률 급증 | 부팅 후 2~3분 대기 수칙 (코드 가드는 미구현 — TODO) | — |
| 17 | **모든 진단 로그 줄을 공유+샌드박스에 이중 기록하고 각각 fsync** + 32KB 미만 child log에 음수 `SEEK_END` → b76에서 브라우저 PID의 io-blk lseek 오류 2,516회, devb-sdmmc CPU 32.73%, `vm_pageio@301` 커널 트랩 | **b77: 공유 debug.log만 32KB 버퍼/최대 5초 flush, fsync 제거, GLib 로그 5초 요약, 최초 무조건 pidin 덤프 제거, signal-handler tail 복사 제거, child log 절대 오프셋 검사** | main.c |

### 참고 문서 (지뢰 지도의 외부 근거)
- Chromium GPU driver bug list (현재 — Adreno 2xx/3xx EGL wait-sync 크래시,
  timestamp-query 결함, Adreno context-lost 복구 실패):
  https://chromium.googlesource.com/chromium/src/+/master/gpu/config/gpu_driver_bug_list.json
- Chromium 과거 우회책 (Adreno `CHROMIUM_copy_texture`의 **단일 copy 크기를
  1,048,576바이트로 제한**하는 `max_copy_texture_chromium_size_1048576`):
  https://chromium.googlesource.com/chromium/src/+/d740da257583289dbebd2eb37e8668928fac5ead/gpu/config/gpu_driver_bug_list.json
  주의: 이는 generic texture upload마다 1MB 후 `glFinish`하라는 규칙이 아니다.
  BB10의 1MB `glFinish` 밸브는 Chromium 아이디어를 더 강하게 적용한 뒤
  실기기 3연속 생존/사망 A/B로 유지가 결정된 별도 장치 우회책이다.
- Qualcomm Adreno Best Practices (타일 렌더러 구조와 배치 원칙의 참고):
  https://docs.qualcomm.com/doc/80-78185-2/topic/mobile_best_practices.html
- freedreno/Mesa (Adreno 타일/GMEM 구조와 Linux DRM 기반 드라이버 참고;
  QNX 드라이버의 drop-in 대체물은 아님):
  https://docs.mesa3d.org/drivers/freedreno.html

## 4. 성능 현황 (2026-07-10 밤 기준)

### 적용 완료 (검증됨)
- **JIT**: baseline+DFG 활성 (jsc-jit.txt=dfg). DFG가 이 32비트 CPU의 최고
  단계 (FTL은 64비트 전용). 하이드레이션 완주(코스피) 달성.
- **JS 힙**: jsc-ram.txt=384 (128의 GC 스래싱 제거). 단, 유휴 킬러와의
  상호작용 의심이 남아 있음 (아래).
- **NEON**: pixman(그리기)·libjpeg-turbo(디코딩) SIMD 활성 (b73).
- 렌더: 원해상도 + zoom 150% (선명). berrybrowser는 절반해상도(흐림)로 속도를 삼.

### 미해결 문제 (우선순위순)
1. **유휴/방치 사망 — b77 검증 대기.** b76 사망 로그에서 Reset 0x100(kernel)
   다음 0x505가 이어졌고, 보존 링버퍼의 PC는 `vm_pageio@301`, 주소공간은
   `devb-sdmmc-rim-msmsdcc`였다. 같은 세션의 GPU는 hangcount=0, 메모리는
   약 1.05GB 여유였지만 브라우저 PID가 58초 동안 io-blk lseek EINVAL을
   2,516회 발생시켰다. b77은 이 저장장치 진단 I/O 폭주만 제거한다.
2. **스켈레톤 이후 채워지는 속도.** DFG·GC·NEON을 다 적용해도 체감 무변
   ("갸우뚱"). berrybrowser(같은 폰, 2.42.5, 절반해상도, 60fps)가 더 빠름
   → 남은 용의자: 네트워크 워터폴(사용자는 아니라고 봄), 프레임 묶인 JS
   스케줄러, 레이아웃, 해상도당 픽셀량, 2.42 컴포지터 개선분.
   **b76 소스에서 워터폴을 무거운 DOM 덤프와 분리함**: 정상 로드 완료 시
   debug.log에 `GATE6_WATERFALL reason=... {count,spanMs,gapMs,netBusyMs,
   transferKB,domContentMs,loadEventMs,firstPaintMs,firstContentfulPaintMs,
   top[8]}` 이 한 번 찍힌다. `dom-probe.txt=off`여도 동작하며 outerHTML은
   직렬화하지 않는다.
3. 시작 느림: 앱 실행→네이버 시작까지 ~13초 (WPE 스모크 ~10초 포함).
   스모크 생략은 renderer_fd 재사용 의존성 때문에 신중히 분리 필요.
4. b74의 복귀 리페인트(숨김→터치 시 화면 정지 수정)와 fps 노브
   (active-frame-ms.txt, 16~100) — 탑재됐으나 미검증.

### 설정 노브 (디바이스 /accounts/1000/shared/misc/BB10browser/)
```
jsc-jit.txt      off|1|dfg (현재 dfg)
jsc-ram.txt      64~1024 MB (현재 384)
gpu-fence.txt    glFinish 간격 프레임 수 (현재 3 — 1 금지!)
upload-budget.txt 드레인 바이트 (기본 1048576, 0=끔)
active-frame-ms.txt 활성 프레임 간격 (기본 33=30fps, 16=60fps) [b74+]
zoom-level.txt   150 (선명 레이아웃 확대)
render-downscale.txt 100 (원해상도; 200=절반해상도)
dom-probe.txt    on|off — 무거운 진단 JS 프로브 + DOM 덤프 (기본 off)
startup-smoke.txt on|off — JSC/placeholder 시작 진단 (b76 기본 off)
tile-coalesce.txt on|off — 완전히 덮인 타일 업데이트 제거 (b76 A/B, 기본 off)
min-frame-ms.txt 정적 프레임 하한 (dynamic이 덮어씀)
```

## 5. 로그 판독법 (실험 검증 필수 절차)

```
debug.log (shared/misc/BB10browser/):
  b77부터 유일한 앱 런타임 로그. appdata data/logs/debug.log는 경로 안내
  한 줄만 기록되며 앱 크래시 때에는 고정 CRASH_SIGNAL 한 줄만 추가된다.
  GATE8_JSC_JIT baseline=N dfg=N     ← JIT 의도 확인
  GATE9_GPU_FENCE interval=N          ← 펜스 설정 적용 확인
  GATE8_JSC_RAM_CAP mb=N
  GATE5_LOAD_URL / LOAD_FINISHED      ← 로드 타이밍 (uptime ms 스탬프)
  GATE9_PACING phase=loading|active|idle|deep-idle
  GATE9_IDLE_HIDE / IDLE_SHOW / FORCE_REPAINT
  GATE9_POISONED_SESSION / STORM      ← 자기방어 발동
  GATE7_MEM_WATCH freemem_mb=N        ← 10초 주기 메모리 추이
  GATE6_WATERFALL reason=... {json}   ← b76 경량 워터폴 (정상 로드마다 1회)

wpe-child-0-N.stderr.log (appdata .../data/logs/):
  wpe-wrapper: ... jsc_jit=true|false ← 웹프로세스의 실제 JIT 상태 (진실!)
  [WEBKIT] bb10 texGL upload-drain kb=N  ← 밸브 작동 증거
  [WEBKIT] bb10 tile-coalesce ...      ← b76 제거 업데이트/픽셀 누계
  [WEBKIT] bb10 texGL upload-fail ... err=0x505 ← 드라이버 오염/압박 서명
  bb10-wpe-backend: backend-trace frame=N interval_ms=N ← 실제 프레임 페이싱
  [WEBKIT] bb10 memoryFootprint=NMB   ← 웹프로세스 힙 추이 (성장 정지=JS 멈춤)

리셋 원인: /var/log/system.info 의 "Reset Cause" (0x505=워치독, 0x100=커널,
0x504=사용자, 0x51e=개발자). 폰 사망 판정은 반드시 BootTime 변화로 (링크
단절≠사망! USB 블립 오판 사례 있음).
```

## 6. 실험 프로토콜 (필수 준수)

1. **변수는 한 번에 하나.** (이 프로젝트 모든 오판이 변수 섞기에서 나옴)
2. **세션 전환은 재부팅으로.** msg::stop/slay 후 재실행은 오염 → 결과 무효.
3. **부팅 후 2~3분 대기 후 실행.**
4. **실험이 실제 실행됐는지 로그로 검증** (jsc_jit=true, interval=N,
   drain 라인 등). "적용했다"와 "작동한다"는 다름 — 래퍼 JIT 차단·pixman
   감지 실패·펜스 0/1 플럼빙 버그 전부 이 함정이었음.
5. 화면 표시 경로 문제(깨짐·정지·유휴사망)는 **백그라운드 실행으로 검증
   불가** — blackberry-deploy launchApp(전면) 또는 사용자 실행으로만.
6. 폰 재부팅·앱 실행/종료·설치는 사용자에게 **사전 고지 후 승인** 받을 것.
7. 사망 발생 시: 재부팅 대기 → debug.log 세션 tail + child 로그 FAILS/드레인
   + Reset Cause 수거 후에 다음 가설. **로그 없이 가설 금지.**

## 7. 다음 작업 큐 (안정성 우선)

1. **b81 canonical-DSO 소크**: Q20을 사용자가 직접 재부팅하고 3분 이상
   기다린 뒤 전면 실행. 네이버 로드→스크롤/탭→30분 방치를 동일 조건으로
   최소 3회 시행한다. 매회 BootTime, b81/프리폴트 적용 로그, Reset Cause를
   확인하며 단일 생존/사망으로 확정하지 않는다.
2. **b82 HTTP 디스크 캐시 단독 축소**: b81에서도 리셋되면 persistent context는
   유지하고 cache model만 `DOCUMENT_VIEWER(0)`로 바꾼다. 약 54.7MB
   `WebKitCache` writer를 막되 쿠키/localStorage는 유지한다. 기존 캐시를 시작
   때 삭제하면 삭제 I/O가 새 변수가 되므로 그대로 둔다.
3. **baseline JIT 단독 A/B**: 같은 BAR에서 `jsc-jit.txt=on`만 적용. DFG와
   동시 CPU 피크의 관계를 판별한다. fence=3과 1MB upload valve는 유지한다.
4. **절반 해상도 단독 A/B**: JIT 조건을 원복한 뒤
   `render-downscale.txt=200`만 적용. 360x320→720x640 확대라 픽셀 작업은
   1/4이지만 native detail 손실은 감수한다. device-scale-factor는 별도 검증
   전 배선하지 않는다.
5. **부팅 직후 180초 가드**: 프리폴트/Screen/EGL/WPE 전에 uptime을 검사하고
   너무 이르면 대기·busy-loop 없이 정상 종료하는 별도 안전장치로 구현한다.
6. 안정성 통과 뒤 속도 트랙: cache model의 재방문 비용, 워터폴 CPU gap,
   tile-coalesce, active-frame-ms를 각각 단일 변수로 측정한다.
7. (장기) WPE 2.42.5 또는 Cascades/QML 전환은 2.40.5 안전 작동점과 비교할
   수 있게 된 후 진행한다.
