import os
import sys
from pathlib import Path

__version__ = "0.1.0"

_HERE = Path(__file__).parent

# Apple platforms get a Mach-O dylib, Windows a DLL, Linux and Android an ELF .so.
if sys.platform in ("darwin", "ios"):
    LIB_NAME = "libPySwiftKit.dylib"
elif sys.platform == "win32":
    LIB_NAME = "PySwiftKit.dll"
else:
    LIB_NAME = "libPySwiftKit.so"

if sys.platform == "win32":
    # Windows has no rpath: an extension module that needs PySwiftKit.dll only
    # finds it in a directory on the DLL search path, so add this one. The
    # handle is kept because the directory is removed again when it is closed.
    _dll_directory = os.add_dll_directory(str(_HERE))


def get_lib_dir() -> str:
    """Return the directory containing the PySwiftKit shared library.

    Use this when building user extension modules to set the correct rpath.

    From a user module's setup.py / build backend:
        rpath = pyswiftkit.get_lib_dir()
        # pass as linker flag: -rpath <rpath>

    The static rpath for user .so files (relative, embedded at link time):
        @loader_path/../../pyswiftkit
        (resolves site-packages/mymodule/mymodule.so → site-packages/pyswiftkit/)
    """
    return str(_HERE)


def get_lib_path() -> str:
    """Return the absolute path to the PySwiftKit shared library."""
    return str(_HERE / LIB_NAME)
