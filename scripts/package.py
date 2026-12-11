"""Create an SDK-layout ZIP with normalized per-entry timestamps."""

from datetime import UTC, datetime
import os
from pathlib import Path
from shutil import copyfileobj
import stat
import sys
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


SOURCE_DATE = datetime.fromtimestamp(int(os.environ["SOURCE_DATE_EPOCH"]), UTC)
ZIP_DATE = (
    SOURCE_DATE.year,
    SOURCE_DATE.month,
    SOURCE_DATE.day,
    SOURCE_DATE.hour,
    SOURCE_DATE.minute,
    SOURCE_DATE.second,
)


def main() -> None:
    work, output = map(Path, sys.argv[1:])
    with ZipFile(output, "w", compression=ZIP_DEFLATED, compresslevel=9) as archive:
        for path in sorted((work / "build-tools").rglob("*")):
            if not path.is_file():
                continue
            info = ZipInfo(path.relative_to(work).as_posix(), ZIP_DATE)
            info.compress_type = ZIP_DEFLATED
            info.compress_level = 9
            info.create_system = 3
            mode = path.stat().st_mode
            if os.name == "nt":
                mode = stat.S_IFREG | (
                    0o755 if path.suffix in {".exe", ".bat"} else 0o644
                )
            info.external_attr = mode << 16
            with path.open("rb") as source, archive.open(info, "w") as member:
                copyfileobj(source, member)


if __name__ == "__main__":
    main()
