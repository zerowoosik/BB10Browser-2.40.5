APP_NAME := BB10Browser
APP_ID := com.example.BB10Browser
BBNDK ?= C:/bbndk_api
SHELL := C:/Windows/System32/cmd.exe
.SHELLFLAGS := /C

HOST_BIN := $(BBNDK)/host_10_3_1_12/win32/x86/usr/bin
QCC := $(HOST_BIN)/qcc.exe
PACKAGER := $(HOST_BIN)/blackberry-nativepackager.bat
STRIP := $(HOST_BIN)/ntoarmv7-strip.exe

DEBUG_OUT := arm/o.le-v7-g
RELEASE_OUT := arm/o.le-v7
BAR_DEBUG := $(APP_NAME)-Device-Debug.bar
BAR_RELEASE := $(APP_NAME)-Device-Release-unsigned.bar

WPE_RUNTIME_ROOT ?= .bb10-build\wpe-runtime\qnx-arm-wpe-soup3-opt
WPE_RUNTIME_LIB_SRC := $(WPE_RUNTIME_ROOT)\lib
WPE_RUNTIME_LIBEXEC_SRC := $(WPE_RUNTIME_ROOT)\libexec
WPE_BACKEND_LIB_SRC := .bb10-build\wpe-backend-bb10-soup3-opt
WPE_DEPS_PREFIX := .bb10-build/wpe-deps-soup3-opt/qnx-arm
WPE_WEBKIT_SONAME ?= libWPEWebKit-2.0.so.1
WPE_WEBKIT_SUPPORT_DIR ?= wpe-webkit-2.0
RUNTIME_PACKAGE_LIB_DIR := package\runtime-lib
RUNTIME_PACKAGE_LIBEXEC_DIR := package\runtime-libexec

SRCS := main.c bbutil.c hangul.c
COMMON_CFLAGS := -Vgcc_ntoarmv7le -Wall -Wextra \
	-march=armv7-a -mthumb -mfpu=neon -mfloat-abi=softfp \
	-DUSING_GL20 \
	-I$(WPE_DEPS_PREFIX)/include \
	-I$(QNX_TARGET)/usr/include/freetype2 \
	-I$(WPE_DEPS_PREFIX)/include/glib-2.0 \
	-I$(WPE_DEPS_PREFIX)/lib/glib-2.0/include \
	-I$(QNX_TARGET)/../target-override/armle-v7/usr/include \
	-I$(QNX_TARGET)/../target-override/usr/include
DEBUG_CFLAGS := $(COMMON_CFLAGS) -g -O2
RELEASE_CFLAGS := $(COMMON_CFLAGS) -O2 -fstack-protector-strong -D_FORTIFY_SOURCE=2 -fPIE

COMMON_LDFLAGS := -L$(QNX_TARGET)/../target-override/armle-v7/lib \
	-L$(QNX_TARGET)/../target-override/armle-v7/usr/lib \
	-L$(WPE_DEPS_PREFIX)/lib \
	-lbps -lscreen -lEGL -lGLESv2 -lfreetype \
	$(WPE_DEPS_PREFIX)/lib/libpng16.so.16 \
	$(WPE_DEPS_PREFIX)/lib/libgobject-2.0.so.0.7400.7 \
	$(WPE_DEPS_PREFIX)/lib/libglib-2.0.so.0.7400.7 \
	$(WPE_DEPS_PREFIX)/lib/libffi.so.9 \
	$(WPE_DEPS_PREFIX)/lib/libpcre2-8.so \
	$(WPE_DEPS_PREFIX)/lib/libintl.so.8 -lm
RELEASE_LDFLAGS := -Wl,-z,relro -Wl,-z,now -pie

.PHONY: all debug release clean prepare-wpe-runtime package-debug package-dev package-wpe-smoke package-release list-bar list-manifest

all: debug

debug:
	@if not exist "$(DEBUG_OUT)" mkdir "$(DEBUG_OUT)"
	$(QCC) $(DEBUG_CFLAGS) -o $(DEBUG_OUT)/$(APP_NAME) $(SRCS) $(COMMON_LDFLAGS)

release:
	@if not exist "$(RELEASE_OUT)" mkdir "$(RELEASE_OUT)"
	$(QCC) $(RELEASE_CFLAGS) -o $(RELEASE_OUT)/$(APP_NAME) $(SRCS) $(RELEASE_LDFLAGS) $(COMMON_LDFLAGS)

clean:
	@if exist "$(DEBUG_OUT)\$(APP_NAME)" del /Q "$(DEBUG_OUT)\$(APP_NAME)"
	@if exist "$(RELEASE_OUT)\$(APP_NAME)" del /Q "$(RELEASE_OUT)\$(APP_NAME)"
	@if exist "$(BAR_DEBUG)" del /Q "$(BAR_DEBUG)"
	@if exist "$(BAR_RELEASE)" del /Q "$(BAR_RELEASE)"
	@if exist "$(RUNTIME_PACKAGE_LIB_DIR)" rmdir /S /Q "$(RUNTIME_PACKAGE_LIB_DIR)"
	@if exist "$(RUNTIME_PACKAGE_LIBEXEC_DIR)" rmdir /S /Q "$(RUNTIME_PACKAGE_LIBEXEC_DIR)"

prepare-wpe-runtime:
	@if not exist "$(WPE_RUNTIME_LIB_SRC)" (echo Missing WPE runtime lib directory: $(WPE_RUNTIME_LIB_SRC) & exit /B 1)
	@if not exist "$(WPE_BACKEND_LIB_SRC)\libWPEBackend-bb10.so" (echo Missing WPE backend library: $(WPE_BACKEND_LIB_SRC)\libWPEBackend-bb10.so & exit /B 1)
	@if not exist "package" mkdir "package"
	@if exist "$(RUNTIME_PACKAGE_LIB_DIR)" rmdir /S /Q "$(RUNTIME_PACKAGE_LIB_DIR)"
	@mkdir "$(RUNTIME_PACKAGE_LIB_DIR)"
	@if exist "$(RUNTIME_PACKAGE_LIBEXEC_DIR)" rmdir /S /Q "$(RUNTIME_PACKAGE_LIBEXEC_DIR)"
	@copy /Y "$(WPE_RUNTIME_LIB_SRC)\*.so*" "$(RUNTIME_PACKAGE_LIB_DIR)\"
	@if exist "$(WPE_RUNTIME_LIB_SRC)\*.dat" copy /Y "$(WPE_RUNTIME_LIB_SRC)\*.dat" "$(RUNTIME_PACKAGE_LIB_DIR)\"
	@if exist "$(WPE_RUNTIME_LIB_SRC)\cacert.pem" copy /Y "$(WPE_RUNTIME_LIB_SRC)\cacert.pem" "$(RUNTIME_PACKAGE_LIB_DIR)\"
	@if exist "$(WPE_RUNTIME_LIB_SRC)\gio" xcopy /E /I /Y "$(WPE_RUNTIME_LIB_SRC)\gio" "$(RUNTIME_PACKAGE_LIB_DIR)\gio\"
	@copy /Y "$(WPE_BACKEND_LIB_SRC)\libWPEBackend-bb10.so" "$(RUNTIME_PACKAGE_LIB_DIR)\"
	@if not exist "$(RUNTIME_PACKAGE_LIB_DIR)\$(WPE_WEBKIT_SONAME)" (echo Missing staged WebKit DSO for strip & exit /B 1)
	$(STRIP) --strip-unneeded "$(RUNTIME_PACKAGE_LIB_DIR)\$(WPE_WEBKIT_SONAME)"
	@if not exist "$(RUNTIME_PACKAGE_LIB_DIR)\$(WPE_WEBKIT_SUPPORT_DIR)" mkdir "$(RUNTIME_PACKAGE_LIB_DIR)\$(WPE_WEBKIT_SUPPORT_DIR)"
	@echo BB10 WPE support directory marker > "$(RUNTIME_PACKAGE_LIB_DIR)\$(WPE_WEBKIT_SUPPORT_DIR)\BB10_WPE_RUNTIME_DIR.txt"
	@if exist "$(WPE_RUNTIME_LIB_SRC)\$(WPE_WEBKIT_SUPPORT_DIR)" xcopy /E /I /Y "$(WPE_RUNTIME_LIB_SRC)\$(WPE_WEBKIT_SUPPORT_DIR)" "$(RUNTIME_PACKAGE_LIB_DIR)\$(WPE_WEBKIT_SUPPORT_DIR)\"
	@if not exist "$(RUNTIME_PACKAGE_LIB_DIR)\$(WPE_WEBKIT_SUPPORT_DIR)\injected-bundle\libWPEInjectedBundle.so" echo Optional WPE injected bundle not packaged; runtime will log WPE_INJECTED_BUNDLE_STATUS present=0
	@if exist "$(WPE_RUNTIME_LIBEXEC_SRC)" xcopy /E /I /Y "$(WPE_RUNTIME_LIBEXEC_SRC)" "$(RUNTIME_PACKAGE_LIBEXEC_DIR)\"
	@if not exist "$(RUNTIME_PACKAGE_LIBEXEC_DIR)\$(WPE_WEBKIT_SUPPORT_DIR)\WPEWebProcess.bin" (echo Missing packaged WPEWebProcess.bin from $(WPE_RUNTIME_LIBEXEC_SRC) & exit /B 1)
	@if not exist "$(RUNTIME_PACKAGE_LIBEXEC_DIR)\$(WPE_WEBKIT_SUPPORT_DIR)\WPENetworkProcess.bin" (echo Missing packaged WPENetworkProcess.bin from $(WPE_RUNTIME_LIBEXEC_SRC) & exit /B 1)
	@if not exist "$(RUNTIME_PACKAGE_LIBEXEC_DIR)\$(WPE_WEBKIT_SUPPORT_DIR)\WPEWebProcess" (echo Missing bundled WPEWebProcess wrapper & exit /B 1)
	@if not exist "$(RUNTIME_PACKAGE_LIBEXEC_DIR)\$(WPE_WEBKIT_SUPPORT_DIR)\WPENetworkProcess" (echo Missing bundled WPENetworkProcess wrapper & exit /B 1)

package-dev: package-wpe-smoke

package-debug: package-wpe-smoke

package-wpe-smoke: debug prepare-wpe-runtime
	$(PACKAGER) -package $(BAR_DEBUG) -devMode -configuration Device-Debug bar-descriptor.xml

package-release: release prepare-wpe-runtime
	$(PACKAGER) -package $(BAR_RELEASE) -devMode -configuration Device-Release bar-descriptor.xml

list-bar: list-manifest

list-manifest: package-wpe-smoke
	$(PACKAGER) -listManifest $(BAR_DEBUG)
