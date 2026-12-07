#!/usr/bin/env python3
"""发布成功后，把源码里的版本号推进到「下一个待发布版本」并写回仓库。

用法：
    python3 scripts/bump_version.py            # 无条件 patch+1、build+1
    python3 scripts/bump_version.py 2.0.53     # 仅当源码版本 <= 2.0.53 时才推进

设计要点：
- 仓库 pubspec.yaml 是版本号的单一事实源，CI 只读不算；
- 若源码版本已经领先于刚发布的版本（说明回写已发生过），直接跳过，避免重复 bump；
- 仅按 patch 递增，与历史 build_number = patch + 10 的规则保持一致。
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from sync_version import ROOT, read_version, sync_version  # noqa: E402


def main() -> None:
    released = ""
    if len(sys.argv) > 1:
        released = sys.argv[1].strip().lstrip("v")

    major, minor, patch, build = read_version(ROOT)

    if released:
        parts = released.split(".")
        if len(parts) != 3:
            raise SystemExit(f"已发布版本格式应为 X.Y.Z，收到 {released!r}")
        rel = tuple(int(p) for p in parts)
        if (major, minor, patch) > rel:
            print(
                f"源码版本 {major}.{minor}.{patch} 已领先已发布 {released}，"
                "说明回写已完成，跳过"
            )
            return

    new_version = f"{major}.{minor}.{patch + 1}"
    new_build = build + 1
    sync_version(new_version, new_build, ROOT)
    print(f"已回写下一个待发布版本：{new_version}+{new_build}")


if __name__ == "__main__":
    main()
