# Codex 이어받기 프롬프트 — 2026-07-11 02:00~03:00 세션분 (Claude 작업)

기본 배경: docs/CODEX_HANDOFF.md 먼저 읽을 것. 이 문서는 Codex 토큰 소진
시점("WebProcess의 두 번째 쓰기 경로를 찾겠다") 이후의 진행분.

## 진행된 것 (b78→b79, 커밋됨)
1. b78: 자식 stdio 로그를 RAM(/dev/shmem)으로 — lib 패치
   wpe-webkit-qnx-childlog-shmem-patch.sh (BB10_WPE_CHILD_LOG_DIR env),
   앱 노브 child-log-dir.txt(기본 /dev/shmem, "flash" 복귀), 감지기·청소 동기화.
   /dev/shmem = flat(서브디렉토리 불가), 재부팅 시 소실.
   결과: 로드 정상 + 워터폴 재확인(gap 13.4s vs net 6.7s = CPU측 지배),
   그러나 로드+10s에 vm_pageio@301/devb-sdmmc/WPEWebProcess 사망.
2. 이론 수정: 쓰기만이 아니라 demand paging(읽기)도 같은 경로.
   b79: browser_prefault_runtime() — 시작 시 주요 바이너리 ~73MB 순차 통독
   (실측 1.7s, GATE0_PREFAULT). prefault-libs.txt=off로 비활성.
3. b79 실전: ~15분 활성 사용 중 사망. 새 증상 = 검은 타일이 스크롤로 번지고
   기존 화면도 검어진 뒤 로드 정지 → 수 분 뒤 리셋. 이때 STORM/POISONED
   로그 없음(RAM 로그 소실로 원인 미검증). kring 판독: vm_pageio@301 +
   devb-sdmmc, 실행 스레드는 slog2info(시스템). 결론: 우리 부하가 창을 여는
   동안 어떤 프로세스의 플래시 I/O든 레이스를 밟는다. 우리 몫 I/O는
   b77/78/79로 거의 소거, 시스템 몫(slog/PPS/WebKit 스토리지)이 남음.

## 사용자 결정 (준수)
- debug.log는 플래시 유지 (RAM화 금지 — 블랙박스).
- 순간 패닉 기록은 커널 kring 몫. 앱은 "서서히 무너지는" 국면의 1회 스냅샷만.

## 최우선: Q5 판별 실험 (진행 중)
Q5(BLACKBERRY-2EE9, 루팅+같은 키, GMT, 부팅 5일째)에 b79 설치 완료.
동일 시나리오(로드→스크롤→탭→15-30분 방치)로:
- Q5 생존 → Classic 개체 eMMC 노화 의심 → 기기 이전
- Q5 사망 → 플랫폼 커널 버그 확정 → b80 계속
주의: USB 링크(169.254.0.1)에 현재 Q5. 작업 전 hostname/BootTime으로 기기 확인.

## 다음 큐
1. Q5 결과 수거·판정
2. b80 (설계 확정, 미착수):
   a. ephemeral 웹컨텍스트 노브(ephemeral.txt, 기본 off) — WebKit의
      쿠키/캐시/localStorage SQLite+fsync 쓰기 제거.
      webkit_web_context_new_ephemeral_fn 심볼은 이미 해석됨(옵셔널),
      컨텍스트 생성부 main.c:4239 부근.
   b. 위기 스냅샷 — POISONED(main.c ~3438)/STORM(~3587-3650) 발동 시
      /dev/shmem 자식 로그 꼬리 ~32KB를 플래시에 세션당 1회 복사.
3. 안정화 후 속도: tile-coalesce.txt=on A/B, active-frame-ms.txt=16(60fps).
4. 예비 카드: berry 소크(berrybrowser로 네이버 30분 — 앱 vs 플랫폼 대조군).

## 로그 판독 갱신
- 새 GATE: GATE0_PREFAULT, GATE8_CHILD_LOG_DIR
- 자식 로그: /dev/shmem/wpe-child-0-9.stderr.log (재부팅 소실!)
- 커널 사망: /var/log/kringbuffer_reset_preserved.tmp —
  vm_pageio@301 / ASPACE(devb-sdmmc) / 실행 스레드 3요소 판독
- 폰 사망 판정은 BootTime 변화로만 (링크 단절 ≠ 사망)
