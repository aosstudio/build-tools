PYTHON ?= python3
BUILD_JOBS ?= 10
LLVM_ROOT ?= /usr
HOST_TRIPLET := x86_64-linux-gnu
JDK_ASSET := aosstudio-jdk-21.0.13.1-2-x86_64-linux-gnu.tar.gz
BUILD_COMMON_PYTHON := $(abspath build-common/python)
export PYTHON BUILD_JOBS LLVM_ROOT HOST_TRIPLET JDK_ASSET
export PYTHONPATH := $(BUILD_COMMON_PYTHON)$(if $(PYTHONPATH),:$(PYTHONPATH))
export PYTHONDONTWRITEBYTECODE := 1

.PHONY: check fetch build verify package-name

check: check-scripts
	$(PYTHON) -m json.tool locks/inputs.json >/dev/null

package-name:
	@printf 'aosstudio-build-tools-%s-%s.zip\n' "$$($(PYTHON) scripts/inputs.py --version)" '$(HOST_TRIPLET)'

fetch:
	mkdir -p out
	flock out/build.lock $(PYTHON) scripts/inputs.py

build:
	mkdir -p out
	flock out/build.lock bash scripts/build.sh

verify:
	flock --shared out/build.lock bash scripts/verify.sh

check-scripts: export MYPYPATH := $(BUILD_COMMON_PYTHON)$(if $(MYPYPATH),:$(MYPYPATH))
include build-common/mk/check.mk
