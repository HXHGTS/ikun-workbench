#!/usr/bin/env python3
"""Sync app version & build number across pubspec.yaml, rust_core/Cargo.toml,
and lib/core/app_version.dart so source code and release packages stay aligned.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit(f"Usage: {sys.argv[0]} <version: X.Y.Z> <build_number: int>")

    version = sys.argv[1].strip().lstrip("v")
    build_raw = sys.argv[2].strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError(f"Invalid semantic version: {version!r}")
    build_number = int(build_raw)
    if build_number <= 0:
        raise ValueError(f"build_number must be > 0, got {build_number}")

    # 1. pubspec.yaml
    pubspec = ROOT / "pubspec.yaml"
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
    cargo = ROOT / "rust_core" / "Cargo.toml"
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
    app_ver = ROOT / "lib" / "core" / "app_version.dart"
    app_ver.write_text(
        "/// 由 scripts/sync_version.py 与 CI 自动与当前发布版本保持同步。\n"
        f"const String kAppVersion = '{version}';\n"
        f"const int kAppBuildNumber = {build_number};\n",
        encoding="utf-8",
    )

    print(f"Version synced [OK]: {version}+{build_number}")


if __name__ == "__main__":
    main()
