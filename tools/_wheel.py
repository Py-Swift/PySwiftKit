"""Rewrite a built wheel with files added or replaced.

A wheel lists every file it holds, with a hash, in <name>.dist-info/RECORD.
Appending to the zip leaves that list short, and PyPI refuses a wheel whose
RECORD does not match its contents. rewrite_wheel() writes a new archive and
a new RECORD for exactly what is in it.
"""
from __future__ import annotations

import base64
import csv
import hashlib
import io
import os
import tempfile
import zipfile
from pathlib import Path
from typing import Callable, Mapping


def _record_row(name: str, data: bytes) -> tuple[str, str, str]:
    digest = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=")
    return name, "sha256=" + digest.decode("ascii"), str(len(data))


def rewrite_wheel(
    wheel: Path,
    *,
    add: Mapping[str, Path],
    drop: Callable[[str], bool] = lambda name: False,
) -> None:
    """Replace `wheel` with a copy that also holds the files in `add`.

    add   archive name -> file on disk. Replaces an entry of the same name.
    drop  called with each existing archive name; True leaves the entry out.
    """
    wheel = Path(wheel)
    fd, tmp_name = tempfile.mkstemp(suffix=".whl", dir=wheel.parent)
    os.close(fd)
    tmp = Path(tmp_name)

    rows: list[tuple[str, str, str]] = []
    record_name = None
    try:
        with zipfile.ZipFile(wheel, "r") as src, zipfile.ZipFile(
            tmp, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6
        ) as dst:
            for item in src.infolist():
                name = item.filename
                if name.endswith(".dist-info/RECORD"):
                    record_name = name
                    continue
                if name in add or drop(name):
                    continue
                data = src.read(name)
                dst.writestr(item, data)
                if not name.endswith("/"):
                    rows.append(_record_row(name, data))

            for name, path in sorted(add.items()):
                data = Path(path).read_bytes()
                # from_file keeps the file's mode, so a library stays executable.
                info = zipfile.ZipInfo.from_file(path, name)
                info.compress_type = zipfile.ZIP_DEFLATED
                dst.writestr(info, data)
                rows.append(_record_row(name, data))

            if record_name is None:
                raise ValueError(f"{wheel.name}: no .dist-info/RECORD")
            rows.append((record_name, "", ""))
            out = io.StringIO()
            csv.writer(out, lineterminator="\n").writerows(rows)
            dst.writestr(record_name, out.getvalue())
        tmp.replace(wheel)
    finally:
        if tmp.exists():
            tmp.unlink()


def files_under(root: Path, prefix: str) -> dict[str, Path]:
    """Every file below `root`, keyed by its archive name under `prefix`."""
    root = Path(root)
    return {
        f"{prefix}/{path.relative_to(root).as_posix()}": path
        for path in sorted(root.rglob("*"))
        if path.is_file()
    }
