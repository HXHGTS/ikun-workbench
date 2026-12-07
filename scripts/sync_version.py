#!/usr/bin/env python3
"""Sync app version & build number across pubspec.yaml, rust_core/Cargo.toml,
and lib/core/app_version.dart so source code and release packages stay aligned.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

VERSION_LINE_RE = re.compile(r"(?m)^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$")


def sync_version(version: str, build_number: int, root: Path = ROOT) -> None:
    """把 version/build 写入 pubspec.yaml、Cargo.toml、app_version.dart 三处。"""
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError(f"Invalid semantic version: {version!r}")
    if int(build_number) <= 0:
        raise ValueError(f"build_number must be > 0, got {build_number}")

    # 1. pubspec.yaml
    pubspec = root / "pubspec.yaml"
    pub_src = pubspec.read_text(encoding="utf-8")
    pub_new, pub_cnt = re.subn(
        r"(?m)^version:\s*\S+.*$",
        f"version: {version}+{build_number}",
        pub_src,
        count=1,
    )
    if pub_cnt != 1:
        raise RuntimeError("Failed to update version in pubspec.yaml")
    pubspec.write_text(pub_new, encoding="utf-8")

    # 2. rust_core/Cargo.toml ([package] version)
    cargo = root / "rust_core" / "Cargo.toml"
    cargo_src = cargo.read_text(encoding="utf-8")
    cargo_new, cargo_cnt = re.subn(
        r'(?m)^version\s*=\s*"[^"]+"',
        f'version = "{version}"',
        cargo_src,
        count=1,
    )
    if cargo_cnt != 1:
        raise RuntimeError("Failed to update version in rust_core/Cargo.toml")
    cargo.write_text(cargo_new, encoding="utf-8")

    # 3. lib/core/app_version.dart
    app_ver = root / "lib" / "core" / "app_version.dart"
    app_ver.write_text(
        "/// 由 scripts/sync_version.py 与 CI 自动与当前发布版本保持同步。\n"
        f"const String kAppVersion = '{version}';\n"
        f"const int kAppBuildNumber = {build_number};\n",
        encoding="utf-8",
    )


def read_version(root: Path = ROOT) -> tuple[int, int, int, int]:
    """读取 pubspec.yaml 里的 X.Y.Z+N，返回 (major, minor, patch, build)。"""
    m = VERSION_LINE_RE.search((root / "pubspec.yaml").read_text(encoding="utf-8"))
    if not m:
        raise RuntimeError("pubspec.yaml 缺少 version: X.Y.Z+N 形式")
    return tuple(int(x) for x in m.groups())  # type: ignore[return-value]


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit(f"Usage: {sys.argv[0]} <version: X.Y.Z> <build_number: int>")

    version = sys.argv[1].strip().lstrip("v")
    build_number = int(sys.argv[2].strip())
    sync_version(version, build_number)
    print(f"Version synced [OK]: {version}+{build_number}")


if __name__ == "__main__":
    main()
