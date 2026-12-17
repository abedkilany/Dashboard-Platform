#!/usr/bin/env python3
"""Fail-closed D01 path ownership verifier; stdlib only, static inspection only."""
from __future__ import annotations
import argparse
import json
import subprocess
import sys
from pathlib import Path, PurePosixPath
from datetime import datetime, timezone


def normalize(grant: str) -> str:
    if not grant or "\\" in grant:
        raise ValueError(f"invalid path grant: {grant!r}")
    path = grant[:-3] if grant.endswith("/**") else grant
    parsed = PurePosixPath(path)
    if parsed.is_absolute() or ".." in parsed.parts or "." in parsed.parts:
        raise ValueError(f"unsafe path grant: {grant!r}")
    if "*" in path:
        raise ValueError(f"wildcard must only be a terminal /**: {grant!r}")
    return path.rstrip("/")


def overlaps(a: str, b: str) -> bool:
    left, right = normalize(a), normalize(b)
    return left == right or left.startswith(right + "/") or right.startswith(left + "/")


def allowed(path: str, grants: list[str]) -> bool:
    candidate = PurePosixPath(path)
    if candidate.is_absolute() or ".." in candidate.parts or "\\" in path:
        return False
    for grant in grants:
        root = normalize(grant)
        if grant.endswith("/**"):
            if path == root or path.startswith(root + "/"):
                return True
        elif path == root:
            return True
    return False


def run(*args: str) -> str:
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT)


def changed_paths(range_base: str, range_head: str | None = None) -> list[str]:
    if range_head:
        changes = run(
            "git", "diff", "--name-status", "--find-renames", range_base, range_head, "--"
        )
    else:
        changes = run("git", "diff", "--name-status", "--find-renames", range_base, "--")
    paths: set[str] = set()
    for row in changes.splitlines():
        fields = row.split("\t")
        if len(fields) >= 3 and fields[0].startswith("R"):
            paths.update(fields[1:3])
        elif len(fields) >= 2:
            paths.add(fields[-1])
    untracked = run("git", "ls-files", "--others", "--exclude-standard")
    paths.update(p for p in untracked.splitlines() if p)
    return sorted(paths)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", required=True)
    parser.add_argument("--worker", required=True, choices=("W1", "W2", "W3"))
    parser.add_argument("--baseline", required=True)
    parser.add_argument(
        "--range-base",
        help="Optional descendant of the pinned baseline; compare only changes after this commit.",
    )
    parser.add_argument(
        "--range-head",
        help="Optional descendant commit to bound the change set (use with --range-base).",
    )
    args = parser.parse_args()
    try:
        data = json.loads(Path(args.manifest).read_text())
        if data.get("schemaVersion") != 1 or data.get("stage") != "D01" or data.get("session") != "S01":
            raise ValueError("unsupported or missing manifest schema/stage/session")
        if data.get("baselineSha") != args.baseline:
            raise ValueError("manifest baseline SHA does not match requested baseline")
        expires = datetime.fromisoformat(data["expiresAtUtc"].replace("Z", "+00:00"))
        if expires.tzinfo is None or datetime.now(timezone.utc) >= expires.astimezone(timezone.utc):
            raise ValueError("ownership assignment has expired")
        range_base = args.range_base or args.baseline
        run("git", "rev-parse", "--verify", range_base + "^{commit}")
        if subprocess.run(
            ["git", "merge-base", "--is-ancestor", args.baseline, range_base],
            check=False,
        ).returncode != 0:
            raise ValueError("range base is not a descendant of the pinned main baseline")
        if args.range_head:
            run("git", "rev-parse", "--verify", args.range_head + "^{commit}")
            if subprocess.run(
                ["git", "merge-base", "--is-ancestor", range_base, args.range_head],
                check=False,
            ).returncode != 0:
                raise ValueError("range head is not a descendant of the selected range base")
        grants_by_worker: dict[str, list[str]] = {}
        for item in data["assignments"]:
            worker = item["worker"]
            grants = item["paths"]
            for grant in grants:
                normalize(grant)
            grants_by_worker[worker] = grants
        for worker, grants in grants_by_worker.items():
            for i, left in enumerate(grants):
                for right in grants[i + 1:]:
                    if overlaps(left, right):
                        raise ValueError(f"overlapping grants for {worker}: {left} / {right}")
        workers = list(grants_by_worker)
        for i, left_worker in enumerate(workers):
            for right_worker in workers[i + 1:]:
                for left in grants_by_worker[left_worker]:
                    for right in grants_by_worker[right_worker]:
                        if overlaps(left, right):
                            raise ValueError(
                                f"overlapping grants across {left_worker}/{right_worker}: {left} / {right}"
                            )
        reserved = data.get("reservedPaths", [])
        grants = grants_by_worker[args.worker]
        for grant in grants:
            for path in reserved:
                if overlaps(grant, path):
                    raise ValueError(f"grant {grant} overlaps reserved path {path}")
        paths = changed_paths(range_base, args.range_head)
        violations = [p for p in paths if not allowed(p, grants)]
        if violations:
            print("UNAUTHORIZED PATHS:", *violations, sep="\n  ", file=sys.stderr)
            return 1
        # Reject any symlink inside the repository, including a newly changed path.
        symlinks = []
        for relative in paths:
            current = Path(".")
            for component in PurePosixPath(relative).parts:
                current /= component
                if current.is_symlink():
                    symlinks.append(relative)
                    break
        if symlinks:
            print("SYMLINK PATHS:", *symlinks, sep="\n  ", file=sys.stderr)
            return 1
        print(
            f"OWNERSHIP OK worker={args.worker} range_base={range_base} "
            f"range_head={args.range_head or 'working-tree'} changed_paths={len(paths)}"
        )
        return 0
    except (OSError, KeyError, ValueError, subprocess.CalledProcessError, json.JSONDecodeError) as exc:
        print(f"OWNERSHIP BLOCKED: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
