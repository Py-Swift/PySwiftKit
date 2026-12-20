"""Inject .xcframework bundles built by setup.py into iOS wheels.

Called from cibuildwheel's repair-wheel-command:
    python {project}/tools/add-ios-frameworks.py {dest_dir}

setup.py's iOS branch stages xcframeworks in build/ios_frameworks/.
Each bundle is injected into every .whl in dest_dir as:
    .frameworks/<name>.xcframework/...
"""
from __future__ import annotations

import argparse
from pathlib import Path

from _wheel import files_under, rewrite_wheel

HERE = Path(__file__).parent.parent  # PySwiftKit/ root


def add_ios_frameworks_to_wheels(wheels_path: str) -> None:
    frameworks_dir = HERE / "build" / "ios_frameworks"
    if not frameworks_dir.exists():
        raise FileNotFoundError(
            f"iOS frameworks staging dir not found: {frameworks_dir}\n"
            "Ensure the iOS swift build completed before the repair step."
        )

    xcframeworks = sorted(d for d in frameworks_dir.iterdir() if d.suffix == ".xcframework")
    if not xcframeworks:
        raise FileNotFoundError(f"No .xcframework bundles found in {frameworks_dir}")

    files: dict[str, Path] = {}
    for xcf in xcframeworks:
        files.update(files_under(xcf, f".frameworks/{xcf.name}"))

    wheels_dir = Path(wheels_path)
    for wheel in sorted(wheels_dir.glob("*.whl")):
        print(f"[add-ios-frameworks] injecting into {wheel.name}")
        for xcf in xcframeworks:
            print(f"  .frameworks/{xcf.name}")
        # Rewritten, not appended to: the wheel's RECORD has to list these too.
        rewrite_wheel(wheel, add=files)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(
        description="Inject .xcframework bundles into iOS wheels as .frameworks/"
    )
    parser.add_argument("wheels_path", help="Directory containing .whl files")
    args = parser.parse_args()
    add_ios_frameworks_to_wheels(args.wheels_path)
