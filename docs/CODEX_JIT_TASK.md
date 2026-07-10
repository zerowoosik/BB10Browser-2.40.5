# Codex 작업 요청 — WPE 2.40.5 JavaScriptCore JIT 크로스빌드 뚫기

## 목표
현재 `libWPEWebKit-1.0.so.3` (WPE 2.40.5)는 `ENABLE_JIT=OFF / ENABLE_C_LOOP=ON`
으로 빌드되어 있다 = **순수 C-loop 인터프리터**. 앱과 래퍼가 `JSC_useJIT=true`
등 환경변수를 아무리 켜도 바이너리에 JIT 코드가 없어 무효다. 네이버
하이드레이션이 느린 주 원인(워터폴 gap 24s = CPU 바운드)이 이것으로 확정됐다.
**진짜 baseline(+선택적 DFG) JIT를 컴파일해 넣는 것**이 이 작업의 목표.

## 결정적 증거 — 이건 이 하드웨어에서 가능하다
같은 폰에서 도는 sw7ft의 BerryBrowserWPE(2.42.5, `libWPEWebKit-2.0.so.1`,
40MB)를 포렌식했다:
- `strings`상 `ARMv7Assembler` 6건, `ExecutableAllocator`/`JITCode` 18건,
  `MacroAssembler` 9건 존재, `cloop`/`llint_op` 0건.
- 우리 b82 lib: `ARMv7Assembler` **0건**, `cloop` **133건**.
→ berry는 **진짜 JIT 컴파일됨**, 우리는 인터프리터. sw7ft가 이 x86→QNX
크로스빌드에서 JIT를 성공시켰다는 뜻. 즉 **뚫는 방법이 존재한다.**

## 이번 세션의 시도와 실패 (2026-07-11)
`tools/wpe/wpe-configure-probe.sh`를 `-DENABLE_JIT=ON -DENABLE_DFG_JIT=ON
-DENABLE_FTL_JIT=OFF -DENABLE_C_LOOP=OFF`로 바꾸고, 기존 빌드 디렉토리
(`/workspace/.bb10-build/wpe-gcc9/configure-wpe-2.40.5-minimal`)에서
`cmake .`로 in-place 재구성 후 증분 빌드했다. CMakeCache는 정상 전환됨
(`ENABLE_JIT:BOOL=ON`, `ENABLE_C_LOOP:BOOL=OFF` 확인). 그러나 링크에서 실패:

```
[49/1481] Linking CXX executable bin/LLIntSettingsExtractor
ld: /workspace/.bb10-build/wpe-deps/qnx-arm/lib/libglib-2.0.so: undefined reference to `pcre2_jit_match_8'
ld: .../libglib-2.0.so: undefined reference to `pcre2_jit_compile_8'
ld: .../libglib-2.0.so: undefined reference to `pcre2_get_error_message_8'
ld: .../libgio-2.0.so: undefined reference to `g_module_supported'
ld: .../libgobject-2.0.so: undefined reference to `ffi_type_void@LIBFFI_BASE_8.0'
collect2: error: ld returned 1 exit status
...
bin/LLIntSettingsExtractor: cannot open `bin/LLIntSettingsExtractor' (No such file or directory)
ninja: build stopped: subcommand failed.
```

## 근본 원인 (두 겹)
1. **표층(링크 실패)**: JIT를 켜면 WebKit이 `LLIntSettingsExtractor`와
   `LLIntOffsetsExtractor` 두 실행파일을 새로 빌드한다. 이들이
   glib/gio/gobject `.so`에 링크되는데 그 전이 의존성(`pcre2-8`, `gmodule-2.0`,
   `ffi`)이 이 타깃의 링크 라인에 안 들어간다. `CMAKE_C_STANDARD_LIBRARIES`
   /`CMAKE_CXX_STANDARD_LIBRARIES`에 `-lintl -lgmodule-2.0 -lffi -lpcre2-8
   -lsocket`가 있는데도 이 executable 타깃엔 적용이 안 되는 듯. (심볼
   `pcre2_jit_match_8`는 `libpcre2-8.so`에 실재함 — 순수 링크라인/순서 문제.)
2. **치명(실행 불가)**: 링크를 고쳐도, 이 두 추출기는 **빌드 도중 실행**되어
   JSC 구조체 오프셋(`LLIntDesiredOffsets.h`/`LLIntAssembly.h`)을 뽑아야 한다.
   그런데 QNX ARM 바이너리로 크로스컴파일되어 **x86 리눅스 빌드 호스트에서
   실행 불가**. qemu-user도 QNX ELF는 못 돌린다(리눅스 시스템콜 ABI라 다름).
   → 원래 `ENABLE_C_LOOP=ON`이었던 게 이 벽 때문일 가능성이 높다.
추가: 되돌릴 때 `cmake . -DENABLE_C_LOOP=ON -DENABLE_JIT=OFF`가 캐시에
**안 먹었다**(계속 JIT=ON 유지) — WebKit 옵션 의존성 시스템이 고수. 깨끗이
되돌리려면 빌드 디렉토리 rm 후 configure-probe.sh로 clean 재구성 필요.
(그래서 configure-probe.sh는 인터프리터 설정으로 revert 커밋해둠 —
커밋 `a41d775`. JIT 재개 시 다시 ON으로.)

## 유력한 해법 경로 (Codex가 판단·시도할 것)
- **A. 추출기를 호스트(x86) 네이티브로 빌드**: WebKit 표준 방식.
  두 extractor + 그 의존(WTF 최소)을 **호스트 컴파일러**로 별도 빌드해
  빌드 중 실행되게 한다. 크로스빌드에서 `-DCMAKE_CROSSCOMPILING_EMULATOR`
  대신 host-tool 분리. 2.40.5 CMake에 이 경로가 있는지 확인 필요.
- **B. 추출기를 BB10 기기에서 네이티브 실행**: BerryCore(아래)가 기기에
  gcc/make를 제공한다. extractor 소스를 기기에서 컴파일·실행해
  `LLIntDesiredOffsets.h`를 뽑아 x86 크로스빌드에 주입. QNX ARM 타깃이니
  기기 실행이 곧 정답 오프셋.
- **C. sw7ft가 한 방법 역추적**: berry가 2.42.5 JIT를 성공시켰으니
  BerryCore/관련 저장소에 빌드 레시피/오프셋 헤더가 있을 수 있다. 우선 조사.
- 표층 링크문제(pcre2/ffi/gmodule)는 어느 경로든 먼저 해결해야 함:
  extractor 타깃의 링크 라이브러리를 명시 추가하는 CMake 패치.

## 제약·주의 (docs/CODEX_HANDOFF.md의 지뢰지도 준수)
- **msync cacheFlush 패치**(`wpe-webkit-qnx-cacheflush-patch.sh`)는 JIT가
  실제 켜지는 순간 **필수**다. 스톡 ARMv7Assembler::cacheFlush는 리눅스
  syscall을 QNX 커널에 쏴 하드리셋시킨다. 이미 파이프라인에 있으니 JIT
  빌드에도 반드시 적용됐는지 바이너리로 검증.
- JIT 켜지면 검증 3중: ①CMakeCache `ENABLE_JIT:BOOL=ON` ②바이너리에
  `ARMv7Assembler`/`ExecutableAllocator` 심볼 존재 & `cloop` 소멸
  ③기기에서 JS 마이크로벤치가 인터프리터 대비 3배+ (env 로그만 믿지 말 것).
- 첫 시험은 baseline만(jsc-jit.txt=on). DFG는 코드만 포함, 기본 off.
- 빌드 인프라: Windows 노드 192.168.0.9(외부 Tailscale 100.120.185.56),
  Docker 볼륨 `bb10browser-workspace`(2.40.5 트리)/`bb10-gcc9-work`(GCC9 QNX8
  툴체인). 대형 빌드는 컨테이너 detach + `docker wait`로.
```

## BerryCore 조사 결과 (기기 네이티브 빌드 가능성)
`github.com/sw7ft/BerryCore` = QNX Extended Userland(BB10용 사전컴파일 바이너리
배포). `packages/`에 **기기 네이티브 빌드툴**이 있다: gcc.zip, make-3.82,
autoconf-2.69, automake-1.16.2, m4, flex-2.6.4, bison-2.5.1, patch, fakeroot.
**없는 것**: cmake, ninja, ruby, python(패키지 목록 기준). `toolchain/`은
기기용이 아니라 "QNX용 크로스컴파일 Docker 컨테이너"로 설명됨. WebKit/WPE
레시피는 저장소 표면엔 없음.
→ **결론**: BB10 기기에서 WebKit 전체를 통째로 빌드하는 건 비현실적(WebKit는
cmake+ninja+ruby(offlineasm!)+perl+python 필수인데 BerryCore packages엔
없음). **그러나** 기기에 gcc/make가 있다는 사실은 위 **해법 B**(작은 extractor
두 개만 기기에서 네이티브 컴파일·실행해 오프셋 헤더 확보)에 직접 쓸 수 있다.
이게 JIT 크로스빌드 벽을 뚫는 가장 유망한 실마리일 수 있음.
