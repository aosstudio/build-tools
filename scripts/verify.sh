#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
python=${PYTHON:-python3}
version=$("$python" scripts/inputs.py --version)
work=$(mktemp -d "$root/out/verify.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
bin="$work/build-tools"
exe=
split_separator=:
export LC_ALL=C TZ=UTC HOME="$work/home" TMPDIR="$work/tmp"
export JAVA_HOME="$work/jdk"
export PATH="$JAVA_HOME/bin:$PATH"
unset JDK_JAVA_OPTIONS JAVA_TOOL_OPTIONS _JAVA_OPTIONS CLASSPATH
mkdir -p "$JAVA_HOME" "$HOME" "$TMPDIR" "$work/classes" "$work/dex" "$work/jar-dex"
tar -xzf "out/inputs/tool/$JDK_ASSET" -C "$JAVA_HOME"
unzip -q "out/dist/aosstudio-build-tools-$version-$HOST_TRIPLET.zip" -d "$work"
native=(aapt aapt2 aidl dexdump split-select zipalign)
if [[ $HOST_OS == windows ]]; then
    exe=.exe
    split_separator=';'
    case "$HOST_ARCH" in
        x86_64) machine=AMD64 ;;
        aarch64) machine=ARM64 ;;
        *) exit 2 ;;
    esac
    for program in "${native[@]}"; do
        "${LLVM_ROOT:-/usr}/bin/llvm-readobj" --file-headers "$bin/$program$exe" |
            grep -F "Machine: IMAGE_FILE_MACHINE_$machine "
    done
elif [[ $HOST_OS == macos ]]; then
    bash "$root/build-common/scripts/check-macho.sh" "$MACOS_ARCH" "$MACOSX_DEPLOYMENT_TARGET" "${native[@]/#/$bin/}"
else
    if [[ $HOST_ARCH == x86_64 ]]; then
        bash "$root/build-common/scripts/check-x86-64-baseline.sh" "$bin"
    fi
    "$python" -m build_common.elf "$HOST_TRIPLET" "$bin" "${native[@]/#/$bin/}"
fi
grep -Fx "Pkg.Revision=$version" "$bin/source.properties"
test -s "$bin/licenses/r8-LICENSE"
test -s "$bin/licenses/libcore-LICENSE"
if [[ $HOST_OS == macos && $MACOS_ARCH == x86_64 && $(uname -m) == arm64 ]] &&
        ! arch -x86_64 /usr/bin/true 2>/dev/null; then
    printf '%s\n' 'Verified x86-64 Mach-O files. Runtime checks require an Intel Mac or Rosetta.'
    exit 0
fi

run_java_tool() {
    local tool=$1
    shift
    if [[ $HOST_OS == windows ]]; then
        MSYS2_ARG_CONV_EXCL='/D;/C' cmd.exe /D /C call "$(cygpath -am "$bin/$tool.bat")" "$@"
    else
        "$bin/$tool" "$@"
    fi
}

javac --release 11 -d "$work/classes" tests/R8Smoke.java
jar --create --file "$work/input.jar" -C "$work/classes" .
for tool in d8 r8 retrace; do
    run_java_tool "$tool" --version | grep -F ' 9.5.28 '
done
run_java_tool d8 --min-api 24 --output "$work/dex" "$work/input.jar"
"$bin/dexdump$exe" "$work/dex/classes.dex" > "$work/dex.txt"
grep -F "Class descriptor  : 'LR8Smoke;'" "$work/dex.txt"
java -jar "$bin/lib/d8.jar" --min-api 24 --output "$work/jar-dex" "$work/input.jar"
test -s "$work/jar-dex/classes.dex"

run_java_tool r8 --classfile --release --lib "$JAVA_HOME" --output "$work/shrunk.jar" \
    --pg-conf "$root/tests/keep.pro" --pg-map-output "$work/mapping.txt" "$work/input.jar"
jar --list --file "$work/shrunk.jar" > "$work/shrunk.txt"
grep -Fx R8Smoke.class "$work/shrunk.txt"
if grep -Fxq Unused.class "$work/shrunk.txt"; then
    printf '%s\n' 'R8 kept the unused fixture class.' >&2
    exit 1
fi
if java -cp "$work/shrunk.jar" R8Smoke crash 2> "$work/stacktrace.txt"; then
    printf '%s\n' 'The fixture did not throw.' >&2
    exit 1
fi
run_java_tool retrace "$work/mapping.txt" "$work/stacktrace.txt" > "$work/retraced.txt"
grep -F 'at Crash.raise(' "$work/retraced.txt"

"$bin/aidl$exe" --help > "$work/aidl-help.txt" 2>&1
grep -Fx "AIDL Compiler: built for platform SDK version ${version%%.*}" "$work/aidl-help.txt"
"$bin/aidl$exe" --lang=java -I "$root/tests/aidl" -o "$work/aidl" "$root/tests/aidl/probe/ITest.aidl"
grep -F 'readVersion' "$work/aidl/probe/ITest.java"
jar --list --file "$bin/core-lambda-stubs.jar" > "$work/lambda.txt"
grep -Fx 'java/lang/invoke/LambdaMetafactory.class' "$work/lambda.txt"
grep -Fx 'java/lang/runtime/SwitchBootstraps.class' "$work/lambda.txt"
if [[ $version != 36.0.0 ]]; then
    grep -Fx 'java/lang/invoke/ConstantBootstraps.class' "$work/lambda.txt"
fi
if [[ $version == 37.0.0 ]]; then
    grep -Fx "java/lang/Enum\$EnumDesc.class" "$work/lambda.txt"
    grep -Fx 'java/lang/EnumDesc.java' "$work/lambda.txt"
fi

"$bin/aapt2$exe" compile --dir tests/framework/res -o "$work/framework-resources.zip"
"$bin/aapt2$exe" link --manifest tests/framework/AndroidManifest.xml \
    -o "$work/framework.apk" "$work/framework-resources.zip"
"$bin/aapt2$exe" compile --dir tests/res -o "$work/resources.zip"
(
    cd "$work"
    "$bin/aapt2$exe" link -I framework.apk --manifest "$root/tests/AndroidManifest.xml" --split "fr.apk${split_separator}fr" \
        -o base.apk resources.zip
    "$bin/aapt$exe" list base.apk | grep -Fx resources.arsc
    "$bin/split-select$exe" --target fr --base base.apk --split fr.apk | grep -Fx fr.apk
)
jar --update --file "$work/base.apk" -C "$work/dex" classes.dex
"$bin/zipalign$exe" -P 16 -f 4 "$work/base.apk" "$work/aligned.apk"
keytool -genkeypair -keystore "$work/test.p12" -storepass changeit -keypass changeit \
    -alias build-tools-test -keyalg RSA -keysize 2048 -validity 1 -dname 'CN=Build Tools Test'
run_java_tool apksigner sign --ks "$work/test.p12" --ks-pass pass:changeit --min-sdk-version 24 \
    --v1-signing-enabled false --v2-signing-enabled true --out "$work/signed.apk" "$work/aligned.apk"
"$bin/zipalign$exe" -c -P 16 4 "$work/signed.apk"
run_java_tool apksigner verify --min-sdk-version 24 --max-sdk-version 37 --verbose "$work/signed.apk" |
    grep -F 'Verified using v2 scheme (APK Signature Scheme v2): true'
printf 'Build Tools %s package verified\n' "$version"
