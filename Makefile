APP_NAME := BB10Browser
APP_ID := com.example.BB10Browser
BBNDK ?= C:/bbndk_api
SHELL := C:/Windows/System32/cmd.exe
.SHELLFLAGS := /C

HOST_BIN := $(BBNDK)/host_10_3_1_12/win32/x86/usr/bin
QCC := $(HOST_BIN)/qcc.exe
PACKAGER := $(HOST_BIN)/blackberry-nativepackager.bat

DEBUG_OUT := arm/o.le-v7-g
RELEASE_OUT := arm/o.le-v7
BAR_DEBUG := $(APP_NAME)-Device-Debug.bar
BAR_RELEASE := $(APP_NAME)-Device-Release-unsigned.bar

JSC_RUNTIME_LIB_SRC := .bb10-build\jsc-runtime\qnx-arm-jsc-smoke\lib
JSC_PACKAGE_LIB_DIR := package\jsc-lib

SRCS := main.c bbutil.c
COMMON_CFLAGS := -Vgcc_ntoarmv7le -Wall -Wextra \
	-DUSING_GL20 \
	-I$(QNX_TARGET)/usr/include/freetype2 \
	-I$(QNX_TARGET)/../target-override/armle-v7/usr/include \
	-I$(QNX_TARGET)/../target-override/usr/include
DEBUG_CFLAGS := $(COMMON_CFLAGS) -g -O0
RELEASE_CFLAGS := $(COMMON_CFLAGS) -O2 -fstack-protector-strong -D_FORTIFY_SOURCE=2 -fPIE

COMMON_LDFLAGS := -L$(QNX_TARGET)/../target-override/armle-v7/lib \
	-L$(QNX_TARGET)/../target-override/armle-v7/usr/lib \
	-lbps -lscreen -lEGL -lGLESv2 -lfreetype -lpng -lm
RELEASE_LDFLAGS := -Wl,-z,relro -Wl,-z,now -pie

.PHONY: all debug release clean prepare-jsc-runtime package-debug package-dev package-release list-bar list-manifest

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
	@if exist "$(JSC_PACKAGE_LIB_DIR)" rmdir /S /Q "$(JSC_PACKAGE_LIB_DIR)"

prepare-jsc-runtime:
	@if not exist "$(JSC_RUNTIME_LIB_SRC)" (echo Missing JSC runtime lib directory: $(JSC_RUNTIME_LIB_SRC) & exit /B 1)
	@if not exist "package" mkdir "package"
	@if exist "$(JSC_PACKAGE_LIB_DIR)" rmdir /S /Q "$(JSC_PACKAGE_LIB_DIR)"
	@mkdir "$(JSC_PACKAGE_LIB_DIR)"
	@copy /Y "$(JSC_RUNTIME_LIB_SRC)\*.so*" "$(JSC_PACKAGE_LIB_DIR)\"

package-dev: debug prepare-jsc-runtime
	$(PACKAGER) -package $(BAR_DEBUG) -devMode -configuration Device-Debug bar-descriptor.xml

package-debug: package-dev

package-release: release prepare-jsc-runtime
	$(PACKAGER) -package $(BAR_RELEASE) -devMode -configuration Device-Release bar-descriptor.xml

list-bar: list-manifest

list-manifest: package-dev
	$(PACKAGER) -listManifest $(BAR_DEBUG)
