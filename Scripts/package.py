#!/usr/bin/env python3
"""Package public sources and a supplied x64 Windows build without publishing."""

import argparse
import subprocess
import tempfile
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[1]
COMMON = ("README.md", "LICENSE", "THIRD_PARTY.md")
SOURCE = (
    ".gitignore", ".github/workflows/checks.yml",
    "Resources/Info.plist", "Scripts/Icon.swift", "Scripts/build.sh",
    "Scripts/check-all.sh", "Scripts/check-ui.sh", "Scripts/package.py",
    "engine/Cargo.toml", "engine/Cargo.lock", "engine/include/ReframeCore.h",
    "windows/Cargo.toml", "windows/Cargo.lock", "windows/build.rs",
    "Docs/menu.png", "Docs/displays.png",
)
PATTERNS = (
    "Docs/*.md", "Benchmarks/*.rs", "Benchmarks/*.go", "Benchmarks/*.py",
    "Benchmarks/*.swift", "Sources/App/*.swift", "Sources/Core/*.swift",
    "Sources/Mac/*.swift", "Tests/*.swift", "engine/src/*.rs", "engine/tests/*.rs",
    "windows/src/*.rs",
)


def check_file(path):
    if path.is_symlink() or any(parent.is_symlink() for parent in path.parents):
        raise ValueError(f"Refusing symbolic link: {path}")
    if not path.is_file():
        raise FileNotFoundError(path)


def sources():
    for name in COMMON + SOURCE:
        yield ROOT / name, name
    for pattern in PATTERNS:
        for path in sorted(ROOT.glob(pattern)):
            if not path.name.startswith("."):
                yield path, path.relative_to(ROOT).as_posix()


def windows(exe):
    check_file(exe)
    with exe.open("rb") as stream:
        header = stream.read(64)
        stream.seek(int.from_bytes(header[60:64], "little"))
        if header[:2] != b"MZ" or stream.read(6) != b"PE\0\0\x64\x86":
            raise ValueError("Expected an x64 Windows executable")
    yield exe, "Reframe.exe"
    for name in COMMON + ("Docs/menu.png", "Docs/displays.png", "Docs/performance.md"):
        yield ROOT / name, name
    sysroot = subprocess.check_output(["rustc", "--print", "sysroot"], text=True).strip()
    docs = Path(sysroot) / "share/doc/rust"
    yield docs / "COPYRIGHT-library.html", "rust/COPYRIGHT-library.html"
    notices = sorted((docs / "licenses").glob("*.txt"))
    if not notices:
        raise FileNotFoundError(docs / "licenses")
    for path in notices:
        if not path.name.startswith("."):
            yield path, "rust/licenses/" + path.name
    llvm = ROOT / ".build/toolchains/llvm-mingw/LICENSE.TXT"
    if llvm.exists() or "x86_64-pc-windows-gnullvm" in exe.parts:
        yield llvm, "llvm-mingw/LICENSE.TXT"


def archive(path, prefix, entries):
    with ZipFile(path, "x", ZIP_DEFLATED, compresslevel=9) as bundle:
        for source, name in entries:
            check_file(source)
            bundle.write(source, prefix + "/" + name)
    with ZipFile(path) as bundle:
        if bundle.testzip() is not None:
            raise ValueError(f"Corrupt archive: {path}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("exe", type=Path)
    args = parser.parse_args()
    build, dist = ROOT / ".build", ROOT / "dist"
    for folder in (build, dist):
        if folder.is_symlink():
            raise ValueError(f"Refusing symbolic link: {folder}")
        folder.mkdir(exist_ok=True)
    stage = Path(tempfile.mkdtemp(prefix="package.", dir=build))
    source = stage / "Reframe-source.zip"
    binary = stage / "Reframe-Windows-x64.zip"
    archive(source, "Reframe", sources())
    archive(binary, "Reframe-Windows", windows(args.exe.absolute()))
    for item in (source, binary):
        target = dist / item.name
        if target.is_symlink() or (target.exists() and not target.is_file()):
            raise ValueError(f"Unsafe output path: {target}")
        if target.exists():
            target.rename(stage / (item.name + ".previous"))
        item.rename(target)
        print(target)


if __name__ == "__main__":
    main()
