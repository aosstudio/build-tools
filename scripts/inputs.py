"""Fetch locked inputs and stage a clean AOSP source tree for a build group."""

import argparse
from collections.abc import Iterable
from concurrent.futures import ThreadPoolExecutor
from base64 import b64decode
from hashlib import sha256
import json
from os import environ
from pathlib import Path
import tarfile
from typing import NotRequired, TypedDict, cast

from build_common.fetch import fetch_verified, sha256_file


ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / "out/inputs"


class Download(TypedDict):
    url: str
    sha256: str
    license: str
    gitiles_text: NotRequired[bool]
    hosts: NotRequired[list[str]]


class Source(Download):
    path: str
    strip: int


class Inputs(TypedDict):
    version: str
    source_epoch: int
    source: dict[str, Source]
    tool: dict[str, Download]


def inputs() -> Inputs:
    return cast(Inputs, json.loads((ROOT / "locks/inputs.json").read_text()))


def tree_digest(path: Path) -> str:
    # Gitiles repacks immutable trees with variable archive headers.
    entries: dict[str, tuple[str, int, str]] = {}
    with tarfile.open(path) as archive:
        for entry in archive:
            if entry.name in entries:
                raise ValueError(f"Duplicate source entry: {entry.name}")
            stream = archive.extractfile(entry) if entry.isfile() else None
            content = entry.linkname
            if stream is not None:
                with stream:
                    content = sha256(stream.read()).hexdigest()
            entries[entry.name] = (entry.type.decode("ascii"), entry.mode, content)
    return sha256(
        json.dumps(entries, sort_keys=True, separators=(",", ":")).encode()
    ).hexdigest()


def fetch(kind: str, name: str, record: Download, *, normalize: bool = False) -> None:
    fetch_verified(
        CACHE / kind / name,
        record["url"],
        record["sha256"],
        checksum=tree_digest if normalize else sha256_file,
        transform=b64decode if record.get("gitiles_text", False) else None,
    )


def stage_members(
    entries: Iterable[tarfile.TarInfo], prefix: str, strip: int
) -> Iterable[tarfile.TarInfo]:
    for entry in entries:
        parts = Path(entry.name).parts[strip:]
        if parts:
            link = entry.linkname
            if entry.islnk():
                link = str(Path(prefix).joinpath(*Path(link).parts[strip:]))
            yield entry.replace(name=str(Path(prefix).joinpath(*parts)), linkname=link)


def prepare(source: Path | None) -> None:
    locked = inputs()
    projects, tools = locked["source"], locked["tool"]
    # Gitiles can return HTTP 503 when several archive requests arrive together.
    with ThreadPoolExecutor(max_workers=2) as pool:
        jobs = [
            pool.submit(fetch, "source", name, entry, normalize=True)
            for name, entry in projects.items()
        ]
        for job in jobs:
            job.result()
    with ThreadPoolExecutor(max_workers=6) as pool:
        host = environ.get("HOST_TRIPLET", "x86_64-linux-gnu")
        jobs = [
            pool.submit(fetch, "tool", name, entry)
            for name, entry in tools.items()
            if "hosts" not in entry or host in entry["hosts"]
        ]
        for job in jobs:
            job.result()
    if source is None:
        return
    for name, entry in projects.items():
        with tarfile.open(CACHE / "source" / name) as archive:
            archive.extractall(
                source,
                stage_members(archive, entry["path"], entry["strip"]),
                filter="data",
            )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path)
    parser.add_argument("--version", action="store_true")
    parser.add_argument("--source-epoch", action="store_true")
    args = parser.parse_args()
    if args.version:
        print(inputs()["version"])
    elif args.source_epoch:
        print(inputs()["source_epoch"])
    else:
        prepare(args.source)


if __name__ == "__main__":
    main()
