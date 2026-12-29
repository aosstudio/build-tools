# Build SDK Build Tools

## Select a version

The default is 36.0.0. Pass `BUILD_TOOLS_VERSION` to `make` to select a different version for fetching, building, printing the package name and verification. For example, after preparing the host, run each build separately.

```sh
make build verify BUILD_TOOLS_VERSION=36.1.0
make build verify BUILD_TOOLS_VERSION=37.0.0
```

The archives coexist in `out/dist/`. Each ZIP contains a `build-tools/` directory. Copy its contents into `<sdk>/build-tools/<version>/` and keep existing versions in their own directories. A project that specifies `buildToolsVersion` needs the matching SDK package.

## Linux

Build natively on Linux x86-64 or ARM64. For glibc, use the corresponding digest-pinned Debian 13 image from AOSStudio JDK. In a clean container, install the host tools as root. The dependency script installs Clang and LLVM 21 from Debian Backports and the distribution's libc++ 22 development packages.

```sh
apt-get update
apt-get install --yes --no-install-recommends ca-certificates curl git make python3 unzip util-linux
git submodule update --init
bash scripts/install-debian-deps.sh
```

```sh
make build
make verify
```

For musl, use the corresponding digest-pinned Alpine 3.24.4 image from AOSStudio JDK. Initialize the submodule, install dependencies with `sh scripts/install-alpine-deps.sh`, and pass `HOST_LIBC=musl` to `make build` and `make verify`.

## macOS

Build on Apple Silicon with Xcode 27.2 (27B52), Bison 3.8 and Python 3.13 or newer. Set `DEVELOPER_DIR` when Xcode 27.2 is installed at a non-default location.

```sh
brew install bison cmake make ninja
export PATH="$(brew --prefix bison)/bin:$PATH"
git submodule update --init
gmake build verify HOST_ARCH=aarch64
gmake build verify HOST_ARCH=x86_64
```

Both targets use the locked ARM64 JDK. The Intel build also compiles a native ARM64 `protoc` from the locked source to generate code before compiling the Intel binaries. Both packages target macOS 12. Verification checks the architecture and deployment target of all six Mach-O executables. The Intel runtime checks require Rosetta on Apple Silicon.

## Windows

Build on Windows x64 or ARM64 with LLVM-MinGW 23.1.7, Python 3.13 or newer, CMake and Ninja. Use an MSYS-compatible Bash with GNU Make, flock, patch, tar and unzip available. On Windows ARM64, the build runs the pinned x64 Protobuf compiler through Windows 11 emulation.

```sh
make build verify PYTHON=python LLVM_ROOT=/c/tools/llvm-mingw
```

The Windows package contains six native executables and batch launchers for the Java tools.

## Inputs and packaging

The `fetch` target prepares the locked inputs separately. The repository's `out/` directory holds the source archives, work directories and output ZIP. Set `BUILD_JOBS` to adjust parallelism. On Linux, set `LLVM_ROOT` to the extracted `usr` prefix when the libc++ development packages are installed outside the system prefix.

The [common lock](../locks/common.json) pins shared source trees and host dependencies. Each version below links to its own lock for the remaining sources, files and archive timestamp. Fetch checks the platform's full SDK version and the upstream Build Tools revision template before compilation. Archive timestamps use the committer time of the matching manifest.

| SDK Build Tools | AOSP manifest | SDK release configuration |
| --- | --- | --- |
| [36.0.0](../locks/36.0.0.json) | [android-16.0.0_r1](https://android.googlesource.com/platform/manifest/+/2e764235335a27ee8cc8efc16baef4c0f6a5b3fe) | [bp2a](https://android.googlesource.com/platform/build/release/+/5da94f17b7a143d754a3b250c08bff210d3b046b/flag_values/bp2a/RELEASE_PLATFORM_SDK_VERSION_FULL.textproto) |
| [36.1.0](../locks/36.1.0.json) | [android-16.0.0_r4](https://android.googlesource.com/platform/manifest/+/15128c9e27cfa599c48d294babd39286ee8f1426) | [bp4a](https://android.googlesource.com/platform/build/release/+/0998133091794b56253fd6bd5c33ed0e0e5bd9de/flag_values/bp4a/RELEASE_PLATFORM_SDK_VERSION_FULL.textproto) |
| [37.0.0](../locks/37.0.0.json) | [android-17.0.0_r1](https://android.googlesource.com/platform/manifest/+/5bc9a7ce1cd78dd53613bbfd0ebf506e1e4adb0f) | [cp2a](https://android.googlesource.com/platform/build/release/+/c85f4aebe46714235599a9bd6430a0fe30c6e8d5/flag_values/cp2a/RELEASE_PLATFORM_SDK_VERSION_FULL.textproto) |

The build compiles the six native tools, apksigner and the lambda stubs. For 37.0.0 it also builds AOSP JarJar with ASM 9.9 to apply [libcore's rule for EnumDesc](https://android.googlesource.com/platform/libcore/+/4ebfb391ee0109d16abe6e2bc965724b940928c5/core-lambda-jarjar-rules.txt) while retaining the original Java source. AAPT2 uses each release's own resource schemas with a shared Protobuf 3.21.12 compiler and runtime. Linux builds target the x86-64 or ARMv8-A baseline. Native builds remap temporary build paths. D8, R8 and Retrace use the published AOSStudio R8 9.5.28 JARs.

The output is `out/dist/aosstudio-build-tools-<version>-<host-triplet>.zip`. The Java launchers use `JAVA_HOME` when set and `java` on `PATH` otherwise. Signing uses the JDK security providers. The standalone package omits the optional native Conscrypt provider, so available algorithms depend on the JDK.

Verification extracts that ZIP, compiles and selects a resource split, generates AIDL bindings, builds and reads DEX, shrinks a fixture and retraces its stack, and aligns, signs and verifies an APK. The standalone D8 version in this package is 9.5.28. AGP supplies its own D8 and R8 as part of the plugin.

## GitHub Actions

Select one SDK version in the manual [Build workflow](../.github/workflows/build.yml). Only `x86_64-linux-gnu` is checked by default. Check `all` to build every ABI regardless of the individual selections. Both macOS targets use `xcode-27`. A successful run on `main` publishes the selected ZIPs to Nightly under their original filenames, leaving other versions and hosts in place.

Run [Release](../.github/workflows/release.yml) on `main` with the same SDK version and a positive build revision starting at `1`. It checks the SDK revision in each corresponding Nightly ZIP and publishes all eight [build targets](../ci/targets.json) together under a single tag such as `v36.1.0-1`. The build revision changes the tag only. Use a new revision for changed bytes.
