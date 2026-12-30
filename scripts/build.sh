#!/usr/bin/env bash
set -euo pipefail
shopt -s nullglob

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
python=${PYTHON:-python3}
jobs=${BUILD_JOBS:-10}
llvm=${LLVM_ROOT:-/usr}
cache="$root/out/inputs/tool"
exe=
case "$HOST_OS:$HOST_ARCH" in
    macos:aarch64|macos:x86_64)
        [[ $(uname -sm) == 'Darwin arm64' ]]
        if [[ -z ${DEVELOPER_DIR:-} && -d /Applications/Xcode_$MACOS_XCODE_VERSION.app/Contents/Developer ]]; then
            export DEVELOPER_DIR=/Applications/Xcode_$MACOS_XCODE_VERSION.app/Contents/Developer
        fi
        if [[ $(/usr/bin/xcodebuild -version) != "Xcode $MACOS_XCODE_VERSION"$'\n'"Build version $MACOS_XCODE_BUILD" ]]; then
            printf 'Select Xcode %s (%s) with DEVELOPER_DIR.\n' "$MACOS_XCODE_VERSION" "$MACOS_XCODE_BUILD" >&2
            exit 1
        fi
        unset TOOLCHAINS
        export SDKROOT
        SDKROOT=$(/usr/bin/xcrun --sdk "macosx$MACOS_XCODE_VERSION" --show-sdk-path)
        cc=/usr/bin/clang
        cxx=/usr/bin/clang++
        ;;
    linux:aarch64|linux:x86_64)
        [[ $(uname -sm) == "Linux $HOST_ARCH" ]]
        filesystem=$(findmnt -n -o FSTYPE -T out)
        case "$filesystem" in
            tmpfs|ramfs) printf '%s\n' 'Use a disk-backed build directory.' >&2; exit 1 ;;
        esac
        case "$HOST_LIBC" in
            gnu)
                cpp_headers="$llvm/lib/llvm-22/include/c++/v1"
                libdir="$llvm/lib/$HOST_TRIPLET"
                llvm_ar='llvm-ar-21'
                ;;
            musl)
                cpp_headers="$llvm/include/c++/v1"
                libdir="$llvm/lib"
                llvm_ar="$llvm/lib/llvm21/bin/llvm-ar"
                ;;
            *) exit 2 ;;
        esac
        test -f "$cpp_headers/vector"
        test -f "$libdir/libc++.a"
        cc=clang-21
        cxx=clang++-21
        ;;
    windows:aarch64|windows:x86_64)
        exe=.exe
        export PATH="$llvm/bin:$PATH"
        cc=$(cygpath -am "$(command -v clang.exe)")
        cxx=$(cygpath -am "$(command -v clang++.exe)")
        [[ $("$cc" -dumpmachine) == "$HOST_ARCH"-w64-windows-gnu ]]
        ;;
    *) exit 2 ;;
esac
version=$("$python" scripts/inputs.py --version)
name="aosstudio-build-tools-$version-$HOST_TRIPLET"
umask 022
work=$(mktemp -d "$root/out/build.XXXXXXXX")
trap 'if (( $? == 0 )); then rm -rf -- "$work"; else printf "Build files kept at %s\n" "$work" >&2; fi' EXIT
export LC_ALL=C TZ=UTC COPYFILE_DISABLE=1 TMPDIR="$work/tmp"
SOURCE_DATE_EPOCH=$("$python" scripts/inputs.py --source-epoch)
export SOURCE_DATE_EPOCH
export JAVA_HOME="$work/jdk"
unset JDK_JAVA_OPTIONS JAVA_TOOL_OPTIONS _JAVA_OPTIONS CLASSPATH
source_dir="$work/source"
package="$work/build-tools"
licenses="$package/licenses"
mkdir -p "$TMPDIR" "$JAVA_HOME" "$source_dir" "$licenses" "$package/lib" \
    "$work/generated" "$root/out/dist"

"$python" scripts/inputs.py --source "$source_dir"
tar -xzf "$cache/$JDK_ASSET" -C "$JAVA_HOME"
tar -xzf "$cache/aosstudio-r8-9.5.28.tar.gz" -C "$work"
export PATH="$JAVA_HOME/bin:$PATH"
if [[ $version != 36.0.0 ]]; then
    # Use the JDK security providers and omit AOSP's optional native Conscrypt integration.
    sed -i.bak '/\/\/ BEGIN-AOSP/,/\/\/ END-AOSP/d' \
        "$source_dir/tools/apksig/src/apksigner/java/com/android/apksigner/ApkSignerTool.java"
    # AOSP bp4a has no release value for resource_readwrite_flags. cp2a enables
    # it via cp1a and enables xml_file_size_limit directly.
    {
        if [[ $version == 36.1.0 ]]; then
            echo '#define android_content_res_resource_readwrite_flags() false'
        else
            echo '#define android_content_res_resource_readwrite_flags() true'
            echo '#define android_content_res_xml_file_size_limit() true'
        fi
    } > "$work/generated/android_content_res.h"
fi
"$python" scripts/java-tools.py "$work" "$package" "$root/out/inputs/source/$version"

generate_operators() {
    local header_root=$1 output=$2
    shift 2
    local headers=("$@")
    "$python" "$cache/generate_operator_out.py" "$header_root" "${headers[@]/#/$header_root/}" > "$output"
}
generate_operators "$source_dir/art/libartbase" "$work/generated/artbase-operators.cc" \
    arch/instruction_set.h base/allocator.h base/unix_file/fd_file.h
dex_headers=(dex/dex_file.h)
if [[ -f $source_dir/art/libdexfile/dex/dex_file_layout.h ]]; then
    dex_headers+=(dex/dex_file_layout.h)
fi
generate_operators "$source_dir/art/libdexfile" "$work/generated/dexfile-operators.cc" \
    "${dex_headers[@]}" dex/dex_instruction.h dex/dex_instruction_utils.h dex/invoke_type.h
if [[ $version == 36.0.0 ]]; then
    patch -f -F 0 -p1 -d "$source_dir/system/libbase" -i "$root/native/const-properties-comparator.patch"
fi
if [[ $HOST_OS == macos ]]; then
    patch -f -F 0 -p1 -d "$source_dir/system/tools/aidl" -i "$root/native/aidl-macos-format.patch"
elif [[ $HOST_OS == windows ]]; then
    patch -f -F 0 -p1 -d "$source_dir/art" -i "$root/native/dexdump-windows-macros.patch"
    patch -f -F 0 -p1 -d "$source_dir/system/tools/aidl" -i "$root/native/aidl-windows-import-paths.patch"
fi

native_flags="-ffile-prefix-map=$work=/build"
cmake_source=$source_dir
cmake_generated="$work/generated"
cmake_jdk=$JAVA_HOME
if [[ $HOST_OS == macos ]]; then
    tar -xzf "$cache/libpng-1.6.59.tar.gz" -C "$work"
    cmake_flags=(
        "-DCMAKE_OSX_SYSROOT=$SDKROOT"
        "-DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET"
        "-DCMAKE_C_FLAGS=$native_flags"
        "-DCMAKE_CXX_FLAGS=$native_flags"
        "-DZLIB_LIBRARY=$SDKROOT/usr/lib/libz.tbd"
        "-DZLIB_INCLUDE_DIR=$SDKROOT/usr/include"
        "-DEXPAT_LIBRARY=$SDKROOT/usr/lib/libexpat.tbd"
        "-DEXPAT_INCLUDE_DIR=$SDKROOT/usr/include"
        "-DPNG_SOURCE_DIR=$work/libpng-1.6.59"
    )
elif [[ $HOST_OS == windows ]]; then
    bash scripts/windows-deps.sh "$work" "$cache" "$licenses" "$jobs" "$cc" "$cxx"
    unzip -q "$cache/win_flex_bison-2.5.25.zip" -d "$work/winflex"
    cmake_source=$(cygpath -am "$source_dir")
    cmake_generated=$(cygpath -am "$work/generated")
    cmake_jdk=$(cygpath -am "$JAVA_HOME")
    win_work=$(cygpath -am "$work")
    native_flags="-ffile-prefix-map=$win_work=/build"
    cmake_flags=(
        "-DCMAKE_C_FLAGS=$native_flags"
        "-DCMAKE_CXX_FLAGS=$native_flags"
        "-DCMAKE_PREFIX_PATH=$win_work/deps"
        "-DZLIB_LIBRARY=$win_work/deps/lib/libzs.a"
        "-DZLIB_INCLUDE_DIR=$win_work/deps/include"
        "-DBISON_EXECUTABLE=$win_work/winflex/win_bison.exe"
        "-DFLEX_EXECUTABLE=$win_work/winflex/win_flex.exe"
        "-DFLEX_INCLUDE_DIR=$win_work/winflex"
        "-DHOST_PROTOC=$(cygpath -am "$cache/protoc-3.21.12-windows-x86_64.exe")"
    )
else
    mkdir "$work/runtime"
    (
        cd "$work/runtime"
        printf 'CREATE libc++.a\nADDLIB %s/libunwind.a\nADDLIB %s/libc++abi.a\nADDLIB %s/libc++.a\nSAVE\nEND\n' \
            "$libdir" "$libdir" "$libdir" | "$llvm_ar" -M
    )
    case "$HOST_ARCH" in
        x86_64) baseline=-march=x86-64 ;;
        aarch64) baseline=-march=armv8-a ;;
    esac
    native_flags="$baseline $native_flags"
    if [[ $HOST_LIBC == musl ]]; then
        native_flags+=' -D_LARGEFILE64_SOURCE'
    fi
    cmake_flags=(
        "-DCMAKE_C_FLAGS=$native_flags"
        "-DCMAKE_CXX_FLAGS=$native_flags -stdlib=libc++ -nostdinc++ -Wno-unused-command-line-argument -isystem \"$cpp_headers\""
        "-DCMAKE_EXE_LINKER_FLAGS=-L\"$work/runtime\" -static-libstdc++ -static-libgcc -Wl,-z,now"
    )
fi
cmake_flags+=(
    -G Ninja -DCMAKE_BUILD_TYPE=Release "-DCMAKE_C_COMPILER=$cc" "-DCMAKE_CXX_COMPILER=$cxx"
    -DCMAKE_CXX_FLAGS_RELEASE='-O2 -DNDEBUG'
    "-DBUILD_TOOLS_VERSION=$version"
    "-DSOURCE_DIR=$cmake_source" "-DGENERATED_DIR=$cmake_generated" "-DJDK_DIR=$cmake_jdk"
)
if [[ $HOST_OS == macos ]]; then
    if [[ $HOST_ARCH == x86_64 ]]; then
        cmake -S native -B "$work/native-protoc" "${cmake_flags[@]}" -DCMAKE_OSX_ARCHITECTURES=arm64
        cmake --build "$work/native-protoc" --parallel "$jobs" --target protoc
        cmake_flags+=("-DHOST_PROTOC=$work/native-protoc/protobuf-build/protoc")
    fi
    cmake_flags+=("-DCMAKE_OSX_ARCHITECTURES=$MACOS_ARCH")
fi
cmake -S native -B "$work/native" "${cmake_flags[@]}"
native=(aapt aapt2 aidl dexdump split-select zipalign)
cmake --build "$work/native" --parallel "$jobs" --target "${native[@]}"
for program in "${native[@]}"; do
    install -m 0755 "$work/native/$program$exe" "$package/$program$exe"
done

install -m 0644 "$source_dir/tools/apksig/LICENSE" "$licenses/AOSP"
install -m 0644 "$cache"/libcore-{LICENSE,NOTICE} "$licenses/"
for project in external/{abseil-cpp,fmtlib,googletest,protobuf,protobuf/third_party/utf8_range,tinyxml2,zopfli} \
    frameworks/base/{libs/androidfw,tools/aapt,tools/aapt2,tools/split-select} \
    build/tools/zipalign system/{core/libcutils,core/libutils,incremental_delivery/incfs/util,libbase,libziparchive,logging/liblog,tools/aidl}; do
    for notice in "$source_dir/$project"/{LICENSE*,NOTICE*,COPYING*}; do
        [[ -f "$notice" ]] || continue
        install -m 0644 "$notice" "$licenses/${project//\//-}-${notice##*/}"
    done
done
if [[ $HOST_OS == macos ]]; then
    install -m 0644 "$work/libpng-1.6.59/LICENSE" "$licenses/libpng"
    bison_bin=$(command -v bison)
    install -m 0644 "${bison_bin%/*}/../share/doc/bison/COPYING" "$licenses/bison"
elif [[ $HOST_OS == windows ]]; then
    install -m 0644 "$cache/winflexbison-2.5.25-COPYING" "$licenses/bison"
    llvm_root=$(cd -- "$(dirname -- "$cc")/.." && pwd)
    install -m 0644 "$llvm_root/LICENSE.TXT" "$licenses/llvm-mingw"
elif [[ $HOST_LIBC == gnu ]]; then
    install -m 0644 /usr/share/common-licenses/GPL-3 "$licenses/"
    for library in libc++-22-dev libc++abi-22-dev libunwind-22-dev; do
        install -m 0644 "$llvm/share/doc/$library/copyright" "$licenses/$library"
    done
    for library in libgcc-s1 zlib1g-dev libexpat1-dev libpng-dev bison flex; do
        install -m 0644 "/usr/share/doc/$library/copyright" "$licenses/$library"
    done
else
    install -m 0644 "$cache"/alpine-*-LICENSE "$licenses/"
    install -m 0644 /usr/share/doc/bison/COPYING "$licenses/bison"
    install -m 0644 /usr/share/doc/flex/COPYING "$licenses/flex"
fi
sed "/^#/d; s/[$]{PLATFORM_SDK_VERSION}/${version%%.*}/" \
    "$root/out/inputs/source/$version/build_tools_source.prop_template" > "$package/source.properties"
"$python" scripts/package.py "$work" "$work/$name.zip"
mv -- "$work/$name.zip" "$root/out/dist/$name.zip"
printf '%s\n' "$root/out/dist/$name.zip"
