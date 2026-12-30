"""Package the Java Build Tools and the pinned standalone R8 release."""

import os
from pathlib import Path
from shutil import copyfile, copytree
import subprocess
import sys
from zipfile import ZipFile, ZipInfo

from package import SOURCE_DATE, ZIP_DATE

R8 = "9.5.28"
JAR_DATE = SOURCE_DATE.isoformat()


def compile_java(options: list[str | Path], sources: list[Path], argfile: Path) -> None:
    if os.name == "nt":
        paths = "".join(f'"{path.as_posix()}"\n' for path in sources)
        argfile.write_text(paths, encoding="utf-8")
        subprocess.run(["javac", *options, f"@{argfile}"], check=True)
    else:
        subprocess.run(["javac", *options, *sources], check=True)


def build_apksigner(source: Path, work: Path, package: Path) -> None:
    cli = source / "src/apksigner/java"
    library = source / "src/main/java"
    kms = library / "com/android/apksig/kms"
    classes = work / "apksigner-classes"
    classes.mkdir()
    sources = sorted(
        path
        for path in library.rglob("*.java")
        if not path.is_relative_to(kms / "aws") and not path.is_relative_to(kms / "gcp")
    ) + sorted(cli.rglob("*.java"))
    compile_java(
        ["-encoding", "UTF-8", "--release", "8", "-d", classes],
        sources,
        work / "apksigner-sources.txt",
    )
    for resource in cli.rglob("*.txt"):
        destination = classes / resource.relative_to(cli)
        destination.parent.mkdir(parents=True, exist_ok=True)
        copyfile(resource, destination)
    (classes / "META-INF").mkdir(exist_ok=True)
    copyfile(source / "LICENSE", classes / "META-INF/LICENSE")
    subprocess.run(
        [
            "jar",
            "--create",
            "--file",
            package / "lib/apksigner.jar",
            "--date",
            JAR_DATE,
            "--main-class",
            "com.android.apksigner.ApkSignerTool",
            "-C",
            classes,
            ".",
        ],
        check=True,
    )
    launcher_name = "apksigner.bat" if os.name == "nt" else "apksigner"
    launcher = package / launcher_name
    upstream_launcher = source / "etc" / launcher_name
    if os.name == "nt":
        # Java 9 removed the extension directory option.
        # https://issuetracker.google.com/issues/71382297
        launcher.write_bytes(
            upstream_launcher.read_bytes().replace(
                b' -Djava.ext.dirs="%frameworkdir%"', b""
            )
        )
    else:
        copyfile(upstream_launcher, launcher)
    launcher.chmod(0o755)


def build_lambda_stubs(source: Path, work: Path, package: Path, inputs: Path) -> None:
    classes = work / "lambda-classes"
    classes.mkdir()
    sources = sorted(source.rglob("*.java"))
    # Libcore stubs import internal APIs from the host JDK while targeting Java 8.
    compile_java(
        [
            "-XDignore.symbol.file",
            "-encoding",
            "UTF-8",
            "-source",
            "8",
            "-target",
            "8",
            "-d",
            classes,
        ],
        sources,
        work / "lambda-sources.txt",
    )
    # Ship the corresponding source with the Classpath-exception stubs.
    for path in sources:
        copyfile(path, classes / path.relative_to(source))
    output = package / "core-lambda-stubs.jar"
    jarjar = work / "source/external/jarjar"
    raw = work / "lambda.jar" if jarjar.is_dir() else output
    subprocess.run(
        [
            "jar",
            "--create",
            "--file",
            raw,
            "--date",
            JAR_DATE,
            "-C",
            classes,
            ".",
        ],
        check=True,
    )
    if jarjar.is_dir():
        # API 37 maps the hidden EnumDesc stub to java.lang.Enum$EnumDesc.
        asm = [inputs / f"asm{part}-9.9.jar" for part in ("", "-commons", "-tree")]
        tool = work / "jarjar-classes"
        copytree(jarjar / "jarjar-resources", tool)
        excluded = {"JarJarMojo.java", "JarJarTask.java", "AntJarProcessor.java"}
        compile_java(
            [
                "--release",
                "17",
                "-encoding",
                "UTF-8",
                "-cp",
                os.pathsep.join(map(str, asm)),
                "-d",
                tool,
            ],
            sorted(
                path for path in jarjar.rglob("*.java") if path.name not in excluded
            ),
            work / "jarjar-sources.txt",
        )
        subprocess.run(
            [
                "java",
                f"-Djava.io.tmpdir={work}",
                "-cp",
                os.pathsep.join(map(str, [tool, *asm])),
                "com.tonicsystems.jarjar.Main",
                "process",
                inputs / "libcore-lambda-rules.txt",
                raw,
                output,
            ],
            check=True,
        )


def install_r8(release: Path, package: Path) -> None:
    libraries = package / "lib"
    copytree(release / "lib", libraries, dirs_exist_ok=True)
    for name, main_class in (
        ("d8", "D8"),
        ("r8", "R8"),
        ("retrace", "retrace.Retrace"),
    ):
        if os.name == "nt":
            launcher = package / f"{name}.bat"
            launcher.write_text(
                "@echo off\n"
                "setlocal\n"
                'set "java=java.exe"\n'
                'if defined JAVA_HOME set "java=%JAVA_HOME%\\bin\\java.exe"\n'
                f'"%java%" -cp "%~dp0lib\\r8-{R8}.jar;%~dp0lib\\r8-runtime\\*" '
                f"com.android.tools.r8.{main_class} %*\n"
                "exit /b %errorlevel%\n",
                encoding="ascii",
                newline="\r\n",
            )
            continue
        script = (release / "bin" / name).read_text()
        parent_path = '")/.."'
        if script.count(parent_path) != 1:
            raise ValueError(f"Unexpected standalone {name} launcher layout")
        launcher = package / name
        launcher.write_text(script.replace(parent_path, '")"'))
        launcher.chmod(0o755)

    # The SDK path also supports tools that launch lib/d8.jar directly.
    classpath = " ".join(
        [f"r8-{R8}.jar"]
        + [
            f"r8-runtime/{jar.name}"
            for jar in sorted((libraries / "r8-runtime").glob("*.jar"))
        ]
    )
    attribute = f"Class-Path: {classpath}"
    continuation = [
        f" {attribute[index : index + 69]}" for index in range(70, len(attribute), 69)
    ]
    manifest = "\r\n".join(
        [
            "Manifest-Version: 1.0",
            "Main-Class: com.android.tools.r8.D8",
            attribute[:70],
            *continuation,
            "",
            "",
        ]
    )
    with ZipFile(libraries / "d8.jar", "w") as launcher_jar:
        entry = ZipInfo("META-INF/MANIFEST.MF", ZIP_DATE)
        entry.create_system = 3
        entry.external_attr = 0o100644 << 16
        launcher_jar.writestr(entry, manifest)
    for name in ("LICENSE", "LIBRARY-LICENSE"):
        copyfile(release / name, package / "licenses" / f"r8-{name}")


def main() -> None:
    work, package, inputs = map(Path, sys.argv[1:])
    source = work / "source"
    build_apksigner(source / "tools/apksig", work, package)
    build_lambda_stubs(source / "libcore/ojluni/src/lambda/java", work, package, inputs)
    install_r8(work / f"aosstudio-r8-{R8}", package)


if __name__ == "__main__":
    main()
