PYTHON ?= python3
BUILD_JOBS ?= 10
LLVM_ROOT ?= /usr
HOST_OS ?= $(if $(filter Windows_NT,$(OS)),windows,$(if $(filter Darwin,$(shell uname -s)),macos,linux))
HOST_ARCH ?= $(if $(filter ARM64,$(PROCESSOR_ARCHITECTURE) $(PROCESSOR_ARCHITEW6432)),aarch64,$(subst arm64,aarch64,$(shell uname -m)))
HOST_LIBC ?= gnu

ifeq ($(HOST_OS),macos)
HOST_TRIPLET := $(HOST_ARCH)-macos
BUILD_TRIPLET := aarch64-macos
MACOS_ARCH := $(subst aarch64,arm64,$(HOST_ARCH))
MACOS_XCODE_VERSION := 27.2
MACOS_XCODE_BUILD := 27B52
MACOSX_DEPLOYMENT_TARGET := 12.0
BUILD_LOCK := lockf -k out/build.lock
VERIFY_LOCK := $(BUILD_LOCK)
export MACOS_ARCH MACOS_XCODE_VERSION MACOS_XCODE_BUILD MACOSX_DEPLOYMENT_TARGET
else ifeq ($(HOST_OS),windows)
HOST_TRIPLET := $(HOST_ARCH)-windows
BUILD_TRIPLET := $(HOST_TRIPLET)
BUILD_LOCK := flock out/build.lock
VERIFY_LOCK := flock --shared out/build.lock
else
HOST_TRIPLET := $(HOST_ARCH)-linux-$(HOST_LIBC)
BUILD_TRIPLET := $(HOST_TRIPLET)
BUILD_LOCK := flock out/build.lock
VERIFY_LOCK := flock --shared out/build.lock
endif

JDK_ASSET := aosstudio-jdk-21.0.13.1-2-$(BUILD_TRIPLET).tar.gz
BUILD_COMMON_PYTHON := $(abspath build-common/python)
export PYTHON BUILD_JOBS LLVM_ROOT HOST_OS HOST_ARCH HOST_LIBC HOST_TRIPLET JDK_ASSET
export PYTHONPATH := $(BUILD_COMMON_PYTHON)$(if $(PYTHONPATH),:$(PYTHONPATH))
export PYTHONDONTWRITEBYTECODE := 1

.PHONY: check fetch build verify package-name

check: check-scripts
	for version in $(basename $(notdir $(wildcard locks/[0-9]*.json))); do \
		BUILD_TOOLS_VERSION=$$version $(PYTHON) scripts/inputs.py --version || exit 1; \
	done

package-name:
	@version=$$($(PYTHON) scripts/inputs.py --version) && printf 'aosstudio-build-tools-%s-%s.zip\n' "$$version" '$(HOST_TRIPLET)'

fetch:
	mkdir -p out
	$(BUILD_LOCK) $(PYTHON) scripts/inputs.py

build:
	mkdir -p out
	$(BUILD_LOCK) bash scripts/build.sh

verify:
	$(VERIFY_LOCK) bash scripts/verify.sh

check-scripts: export MYPYPATH := $(BUILD_COMMON_PYTHON)$(if $(MYPYPATH),:$(MYPYPATH))
include build-common/mk/check.mk
