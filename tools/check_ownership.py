#!/usr/bin/env python3
"""Fail-closed D01 path ownership verifier; stdlib only, static inspection only."""
from __future__ import annotations
import argparse
import json
import subprocess
import sys
from pathlib import Path, PurePosixPath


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


def changed_paths(baseline: str) -> list[str]:
    changes = run("git", "diff", "--name-status", "--find-renames", baseline, "--")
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
    args = parser.parse_args()
    try:
        data = json.loads(Path(args.manifest).read_text())
        if data.get("schemaVersion") != 1 or data.get("stage") != "D01" or data.get("session") != "S01":
            raise ValueError("unsupported or missing manifest schema/stage/session")
        if data.get("baselineSha") != args.baseline:
            raise ValueError("manifest baseline SHA does not match requested baseline")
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
        reserved = data.get("reservedPaths", [])
        grants = grants_by_worker[args.worker]
        for grant in grants:
            for path in reserved:
                if overlaps(grant, path):
                    raise ValueError(f"grant {grant} overlaps reserved path {path}")
        violations = [p for p in changed_paths(args.baseline) if not allowed(p, grants)]
        if violations:
            print("UNAUTHORIZED PATHS:", *violations, sep="\n  ", file=sys.stderr)
            return 1
        # Reject any symlink inside the repository, including a newly changed path.
        symlinks = [p for p in changed_paths(args.baseline) if Path(p).is_symlink()]
        if symlinks:
            print("SYMLINK PATHS:", *symlinks, sep="\n  ", file=sys.stderr)
            return 1
        print(f"OWNERSHIP OK worker={args.worker} changed_paths={len(changed_paths(args.baseline))}")
        return 0
    except (OSError, KeyError, ValueError, subprocess.CalledProcessError, json.JSONDecodeError) as exc:
        print(f"OWNERSHIP BLOCKED: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
