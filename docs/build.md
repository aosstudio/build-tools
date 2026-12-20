# Build SDK Build Tools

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

The [input lock](../locks/inputs.json) records the Android 16 project revisions and the AOSStudio JDK and standalone R8 Release assets. The build compiles the six native tools, builds apksigner and the lambda stubs, and assembles D8, R8 and Retrace using the published R8 9.5.28 JARs.

Archive timestamps use the committer timestamp of the locked Android 16.0.0 r1 manifest. Linux builds target the x86-64 or ARMv8-A baseline. Native builds remap temporary build paths. [Manifest commit](https://android.googlesource.com/platform/manifest/+/2e764235335a27ee8cc8efc16baef4c0f6a5b3fe)

The output is `out/dist/aosstudio-build-tools-36.0.0-<host-triplet>.zip`. Nightly publishes the ZIP under its original filename. Its `build-tools/` directory corresponds to the contents of `<sdk>/build-tools/36.0.0/` after SDK installation. The Java launchers use `JAVA_HOME` when set and `java` on `PATH` otherwise.

Verification extracts that ZIP, compiles and selects a resource split, generates AIDL bindings, builds and reads DEX, shrinks a fixture and retraces its stack, and aligns, signs and verifies an APK. The standalone D8 version in this package is 9.5.28. AGP supplies its own D8 and R8 as part of the plugin.

## GitHub Actions

The manual Build workflow has a checkbox for each ABI. Only `x86_64-linux-gnu` is checked by default. Check `all` to build every ABI regardless of the individual selections. Both macOS targets use `xcode-27`. A successful run on `main` publishes the selected ZIPs to Nightly. [Build workflow](../.github/workflows/build.yml)

Run [Release](../.github/workflows/release.yml) on `main` with a positive build revision starting at `1`. It checks the SDK revision in each Nightly ZIP and publishes all eight [build targets](../ci/targets.json) together under a single tag such as `v36.0.0-1`. The build revision changes the tag only. Use a new revision for changed bytes.
