"""Check an installed pyswiftkit wheel against the interpreter running this.

Run by cibuildwheel after each wheel is built and installed (test-command in
pyproject.toml):

    python tools/check_wheel.py

Two things are checked:

  * the library loads. Every Python symbol it needs has to exist in this
    interpreter, and every other library it needs has to be found from where
    the wheel put it.
  * it was compiled for this Python version. The library carries the
    PY_VERSION_HEX of the headers it was built with; a build that picked up
    another version's headers, or reused another version's objects, still
    loads, and then reads Python's structures with the wrong layout.
"""
from __future__ import annotations

import ctypes
import os
import sys

import pyswiftkit


def main() -> int:
    path = pyswiftkit.get_lib_path()
    if not os.path.isfile(path):
        print(f"check_wheel: {path} is not in the installed package", file=sys.stderr)
        return 1

    if sys.platform == "win32":
        lib = ctypes.CDLL(path)
    else:
        # RTLD_NOW: look up every symbol now instead of on first use.
        lib = ctypes.CDLL(path, mode=os.RTLD_NOW)

    built = ctypes.c_uint.in_dll(lib, "PySwiftKit_PythonVersionHex").value
    built_for = (built >> 24, (built >> 16) & 0xFF)
    running = tuple(sys.version_info[:2])
    name = os.path.basename(path)
    if built_for != running:
        print(
            f"check_wheel: {name} was compiled for Python "
            f"{built_for[0]}.{built_for[1]}, and this is Python "
            f"{running[0]}.{running[1]}",
            file=sys.stderr,
        )
        return 1

    print(
        f"check_wheel: pyswiftkit {pyswiftkit.__version__}: {name} loads in "
        f"Python {sys.version.split()[0]} and was compiled for "
        f"{built_for[0]}.{built_for[1]}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
