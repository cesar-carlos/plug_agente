"""Run whole test files once across the Linux CI matrix."""
import argparse
from pathlib import Path
import subprocess


def shard_command(root: Path, total: int, index: int) -> list[str]:
    if not 0 <= index < total:
        raise ValueError("Invalid shard index or count")
    # Sorting relative paths gives each runner the same order. Stride across
    # directories to spread expensive widget suites across the workers.
    files = sorted(
        path.relative_to(root).as_posix()
        for path in (root / "test").rglob("*_test.dart")
        if path.is_file()
    )
    selected = files[index::total]
    if not selected:
        raise ValueError("Empty Flutter shard")
    return ["flutter", "test", "--no-pub", "--exclude-tags", "live || slow || perf", *selected]


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--total-shards", type=int, required=True)
    parser.add_argument("--shard-index", type=int, required=True)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    command = shard_command(root, args.total_shards, args.shard_index)
    print(f"Flutter shard {args.shard_index}: {len(command) - 5} files", flush=True)
    raise SystemExit(subprocess.run(command, cwd=root, check=False).returncode)
