#!/usr/bin/env python3
"""Fail-closed, stage/session-aware path ownership audit (stdlib only)."""
from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
import sys
from datetime import datetime, timezone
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


def overlaps(left: str, right: str) -> bool:
    a, b = normalize(left), normalize(right)
    return a == b or a.startswith(b + "/") or b.startswith(a + "/")


def allowed(path: str, grants: list[str]) -> bool:
    candidate = PurePosixPath(path)
    if candidate.is_absolute() or ".." in candidate.parts or "\\" in path:
        return False
    for grant in grants:
        root = normalize(grant)
        if grant.endswith("/**") and (path == root or path.startswith(root + "/")):
            return True
        if not grant.endswith("/**") and path == root:
            return True
    return False


def run(*args: str) -> str:
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT)


def changed_paths(range_base: str, range_head: str | None) -> list[str]:
    command = ["git", "diff", "--name-status", "--find-renames", "--no-ext-diff"]
    command.append(range_base)
    if range_head:
        command.append(range_head)
    command.append("--")
    changes = run(*command)
    paths: set[str] = set()
    for row in changes.splitlines():
        fields = row.split("\t")
        if len(fields) >= 3 and (fields[0].startswith("R") or fields[0].startswith("C")):
            paths.update(fields[1:3])
        elif len(fields) >= 2:
            paths.add(fields[-1])
    if range_head is None:
        paths.update(
            p for p in run("git", "ls-files", "--others", "--exclude-standard").splitlines() if p
        )
    return sorted(paths)


def symlink_paths(commit: str, paths: list[str]) -> set[str]:
    if not paths:
        return set()
    entries = run("git", "ls-tree", "-r", "--full-tree", "-z", commit).split("\0")
    links = set()
    for entry in entries:
        if not entry:
            continue
        metadata, path = entry.split("\t", 1)
        mode = metadata.split(" ", 1)[0]
        if mode == "120000":
            links.add(path)
    bad: set[str] = set()
    for changed in paths:
        parts = PurePosixPath(changed).parts
        for index in range(1, len(parts) + 1):
            if PurePosixPath(*parts[:index]).as_posix() in links:
                bad.add(changed)
                break
    return bad


def worktree_symlink_paths(paths: list[str]) -> set[str]:
    bad: set[str] = set()
    for relative in paths:
        current = Path(".")
        for component in PurePosixPath(relative).parts:
            current /= component
            if current.is_symlink():
                bad.add(relative)
                break
    return bad


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", required=True)
    parser.add_argument(
        "--expected-manifest-sha256",
        required=True,
        help="SHA-256 recorded by the manager outside this checkout before worker dispatch",
    )
    parser.add_argument("--worker", required=True)
    parser.add_argument("--expected-workers", required=True, nargs="+")
    parser.add_argument("--stage", required=True)
    parser.add_argument("--session", required=True)
    parser.add_argument("--baseline", required=True, help="Pinned parent SHA in the manifest")
    parser.add_argument("--range-base", help="Descendant commit from which to audit changes")
    parser.add_argument("--range-head", help="Optional descendant commit bounding the audit")
    parser.add_argument(
        "--historical-audit",
        action="store_true",
        help="Audit an expired reservation for recordkeeping only; not authorization to write.",
    )
    args = parser.parse_args()

    try:
        expected_digest = args.expected_manifest_sha256.lower()
        if len(expected_digest) != 64 or any(c not in "0123456789abcdef" for c in expected_digest):
            raise ValueError("--expected-manifest-sha256 must be 64 hexadecimal characters")
        manifest_bytes = Path(args.manifest).read_bytes()
        actual_digest = hashlib.sha256(manifest_bytes).hexdigest()
        if actual_digest != expected_digest:
            raise ValueError(
                "manifest SHA-256 does not match the independently supplied manager anchor "
                f"(expected {expected_digest}, got {actual_digest})"
            )
        data = json.loads(manifest_bytes)
        if data.get("schemaVersion") != 1:
            raise ValueError("unsupported ownership manifest schema")
        if data.get("stage") != args.stage or data.get("session") != args.session:
            raise ValueError("manifest stage/session do not match the explicit expectation")
        if data.get("baselineSha") != args.baseline:
            raise ValueError("manifest pinned parent does not match --baseline")
        if data.get("pinnedParentSha", args.baseline) != args.baseline:
            raise ValueError("manifest pinnedParentSha does not match --baseline")
        if not args.historical_audit and not data.get("reservationAuthority"):
            raise ValueError("active reservation has no manager/owner authority reference")

        expires = datetime.fromisoformat(data["expiresAtUtc"].replace("Z", "+00:00"))
        if expires.tzinfo is None:
            raise ValueError("expiresAtUtc must include a timezone")
        expired = datetime.now(timezone.utc) >= expires.astimezone(timezone.utc)
        if expired and not args.historical_audit:
            raise ValueError("ownership assignment has expired")

        expected = list(dict.fromkeys(args.expected_workers))
        if len(expected) != len(args.expected_workers) or not expected:
            raise ValueError("expected worker list is empty or contains duplicates")
        declared = data.get("requiredWorkers", expected)
        if declared != expected:
            raise ValueError("requiredWorkers does not match the explicit expected worker list")

        assignments = data["assignments"]
        workers = [item.get("worker") for item in assignments]
        if any(not worker for worker in workers) or len(workers) != len(set(workers)):
            raise ValueError("assignment owners are missing or duplicated")
        if set(workers) != set(expected):
            raise ValueError("assignments do not include every expected owner exactly once")
        grants_by_worker: dict[str, list[str]] = {}
        for item in assignments:
            worker = item["worker"]
            grants = item.get("paths")
            if not isinstance(grants, list) or not grants:
                raise ValueError(f"worker {worker} has no path grants")
            if len(grants) != len(set(grants)):
                raise ValueError(f"duplicate path grants for {worker}")
            for grant in grants:
                normalize(grant)
            grants_by_worker[worker] = grants

        for worker, grants in grants_by_worker.items():
            for index, left in enumerate(grants):
                for right in grants[index + 1 :]:
                    if overlaps(left, right):
                        raise ValueError(f"overlapping grants for {worker}: {left} / {right}")
        for i, left_worker in enumerate(expected):
            for right_worker in expected[i + 1 :]:
                for left in grants_by_worker[left_worker]:
                    for right in grants_by_worker[right_worker]:
                        if overlaps(left, right):
                            raise ValueError(
                                f"overlapping grants across {left_worker}/{right_worker}: "
                                f"{left} / {right}"
                            )

        reserved = data.get("reservedPaths", [])
        if len(reserved) != len(set(reserved)):
            raise ValueError("duplicate reserved paths")
        for item in assignments:
            for grant in item["paths"]:
                for path in reserved:
                    if overlaps(grant, path):
                        raise ValueError(f"grant {grant} overlaps reserved path {path}")

        if args.worker not in grants_by_worker:
            raise ValueError(f"worker {args.worker} has no assignment")
        range_base = args.range_base or args.baseline
        run("git", "rev-parse", "--verify", args.baseline + "^{commit}")
        run("git", "rev-parse", "--verify", range_base + "^{commit}")
        if subprocess.run(
            ["git", "merge-base", "--is-ancestor", args.baseline, range_base], check=False
        ).returncode != 0:
            raise ValueError("range base is not a descendant of the pinned parent")
        if args.range_head:
            run("git", "rev-parse", "--verify", args.range_head + "^{commit}")
            if subprocess.run(
                ["git", "merge-base", "--is-ancestor", range_base, args.range_head],
                check=False,
            ).returncode != 0:
                raise ValueError("range head is not a descendant of the selected range base")

        paths = changed_paths(range_base, args.range_head)
        violations = [path for path in paths if not allowed(path, grants_by_worker[args.worker])]
        if violations:
            print("UNAUTHORIZED PATHS:", *violations, sep="\n  ", file=sys.stderr)
            return 1

        tree_head = args.range_head or run("git", "rev-parse", "HEAD").strip()
        symlinks = symlink_paths(range_base, paths) | symlink_paths(tree_head, paths)
        if args.range_head is None:
            symlinks |= worktree_symlink_paths(paths)
        if symlinks:
            print("SYMLINK PATHS:", *sorted(symlinks), sep="\n  ", file=sys.stderr)
            return 1

        mode = "AUDIT ONLY" if args.historical_audit else "OWNERSHIP OK"
        print(
            f"{mode} stage={args.stage} session={args.session} worker={args.worker} "
            f"pinned_parent={args.baseline} range_base={range_base} "
            f"range_head={args.range_head or 'working-tree'} changed_paths={len(paths)}"
        )
        return 0
    except (OSError, KeyError, TypeError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"OWNERSHIP BLOCKED: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
