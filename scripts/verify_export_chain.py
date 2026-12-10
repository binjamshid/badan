#!/usr/bin/env python3
"""Verify a folder of BADAN delta-export JSON bundles forms an intact incremental chain.

EPIC-17 / §22.6. A delta export lets automation ship only what is new — but "only what is new"
is a claim a consumer has to be able to *check*, or a dropped run silently desyncs their store.
Each delta bundle's manifest therefore carries a `previous_manifest_sha` (the prior bundle's
sha256) plus `cursor_before` / `cursor_after` watermarks. This script reads a folder of those
bundles and proves three things a healthy chain must satisfy:

  1. LINKS      every non-root bundle's `previous_manifest_sha` equals sha256(the prior bundle
                file) — the hashes actually chain, so no bundle was altered in transit.
  2. NO GAPS    the bundles form a single unbroken chain: exactly one root, every other bundle
                reachable by following the links, nothing orphaned or forked.
  3. MONOTONIC  cursors never move backwards — `cursor_before[n] == cursor_after[n-1]` where both
                are present, and `cursor_after` is non-decreasing — so no run re-opened a window
                an earlier run already closed or skipped one.

A "bundle" here is any *.json file in the folder whose top-level object carries a `manifest`
object with an `export_id` (BADAN's JSON export shape). Files that don't match are ignored, so a
folder that also holds README/manifest-index files is fine. Malformed JSON or unreadable files
are errors: their bundle identity cannot be safely established.

The chain link is deliberately the sha of the *bundle file on disk*, not of the embedded manifest
object (which cannot contain its own hash). That is exactly what a consumer can recompute, so this
script and a downstream store agree by construction.

Usage:
    verify_export_chain.py <folder> [--json]

Exit code 0 when the chain verifies, 1 when it does not (or on a usage error). `--json` prints a
machine-readable result instead of human text; either way a failure lists every problem found, not
just the first. A single missing predecessor at the beginning is allowed as a mid-history
window; verification does not prove that exports outside this folder exist or validate all
health-record fields against the export schema.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path


def _instant(value: str | None) -> datetime | None:
    """Parse a §22.1 timestamp into an aware datetime, or None if it isn't one.

    Cursors are compared as INSTANTS, not as strings. BADAN renders both manifest cursors in UTC
    today, where lexical order happens to equal chronological order — but that is a property of the
    current writer, not of the contract (§22.1 timestamps carry their original offset), and a
    string comparison would silently call `…T10:40:00+02:00` "later than" the identical instant
    written `…T08:40:00+00:00`. Parsing costs nothing and cannot be wrong for the right reason.
    """
    if not isinstance(value, str):
        return None
    try:
        instant = datetime.fromisoformat(value)
        return instant if instant.tzinfo is not None and instant.utcoffset() is not None else None
    except ValueError:
        return None


@dataclass
class Bundle:
    """One parsed delta bundle: its file, its own sha256, and the manifest fields the chain needs."""
    path: Path
    sha256: str
    export_id: str
    is_delta: bool
    cursor_before: str | None
    cursor_after: str | None
    previous_manifest_sha: str | None
    generated_at: str | None


@dataclass
class Result:
    ok: bool
    order: list[str] = field(default_factory=list)  # export_ids in chain order
    errors: list[str] = field(default_factory=list)
    count: int = 0


def _load_bundle(path: Path) -> Bundle | None:
    """Read once so the parsed manifest and digest describe the same bytes.

    Non-bundle JSON is ignored; malformed or unreadable JSON fails closed because we
    cannot determine whether a missing export was hidden by the parsing failure.
    """
    try:
        payload = path.read_bytes()
        doc = json.loads(payload)
    except OSError as exc:
        raise ValueError(f"{path.name}: cannot read JSON file ({type(exc).__name__})") from exc
    except (json.JSONDecodeError, UnicodeDecodeError) as exc:
        raise ValueError(f"{path.name}: invalid JSON; cannot establish bundle identity") from exc
    if not isinstance(doc, dict):
        return None
    manifest = doc.get("manifest")
    if not isinstance(manifest, dict) or "export_id" not in manifest:
        return None
    export_id = manifest["export_id"]
    if not isinstance(export_id, str) or not export_id.strip():
        raise ValueError(f"{path.name}: export_id must be a non-empty string")
    is_delta = manifest.get("is_delta", False)
    if not isinstance(is_delta, bool):
        raise ValueError(f"{path.name}: is_delta must be a boolean")
    previous = manifest.get("previous_manifest_sha")
    if previous is not None and (not isinstance(previous, str) or
                                 re.fullmatch(r"[0-9a-f]{64}", previous) is None):
        raise ValueError(f"{path.name}: previous_manifest_sha must be null or a lowercase SHA-256 digest")
    return Bundle(
        path=path,
        sha256=hashlib.sha256(payload).hexdigest(),
        export_id=export_id,
        is_delta=is_delta,
        cursor_before=manifest.get("cursor_before"),
        cursor_after=manifest.get("cursor_after"),
        previous_manifest_sha=previous,
        generated_at=manifest.get("generated_at"),
    )


def verify_folder(folder: Path) -> Result:
    if not folder.is_dir():
        return Result(ok=False, errors=[f"not a directory: {folder}"])

    errors: list[str] = []
    bundles: list[Bundle] = []
    try:
        paths = sorted(folder.glob("*.json"))
    except OSError as exc:
        return Result(ok=False, errors=[f"cannot list JSON files ({type(exc).__name__})"])
    for path in paths:
        try:
            bundle = _load_bundle(path)
        except ValueError as exc:
            errors.append(str(exc))
            continue
        if bundle is not None:
            bundles.append(bundle)
    if not bundles:
        return Result(ok=False, errors=errors + [f"no JSON export bundles found in {folder}"])

    by_export_id: dict[str, Bundle] = {}
    by_sha: dict[str, Bundle] = {}
    for b in bundles:
        if b.export_id in by_export_id:
            errors.append(f"duplicate export_id in {b.path.name} and {by_export_id[b.export_id].path.name}")
        by_export_id[b.export_id] = b
        for field_name in ("cursor_before", "cursor_after", "generated_at"):
            raw = getattr(b, field_name)
            if raw is not None and _instant(raw) is None:
                errors.append(f"{b.path.name}: {field_name} must be an ISO-8601 timestamp with an explicit timezone")
        before, after = _instant(b.cursor_before), _instant(b.cursor_after)
        if before is not None and after is not None and after < before:
            errors.append(f"{b.path.name}: cursor_after is before cursor_before — the cursor moved backwards")
        if b.sha256 in by_sha:
            # Two byte-identical bundles: the chain can't be a line if a node has two identities.
            errors.append(
                f"duplicate bundle bytes: {b.path.name} and {by_sha[b.sha256].path.name} "
                f"have the same sha256 {b.sha256}"
            )
        by_sha[b.sha256] = b

    # A "root" is a bundle whose predecessor is not in this folder — either it declares no
    # previous_manifest_sha (a fresh chain, or a post-"re-export everything" restart) or it points at
    # a bundle outside the folder. The latter is only legitimate for ONE bundle (the chain's window
    # starting mid-history); a second one means a link is dangling — a gap or a tampered file.
    declared_roots = [b for b in bundles if not b.previous_manifest_sha]
    dangling = [b for b in bundles if b.previous_manifest_sha and b.previous_manifest_sha not in by_sha]
    roots = declared_roots + dangling

    if len(roots) != 1:
        # Name the actual defect per bundle rather than only "N roots" — a dangling
        # previous_manifest_sha is a missing or altered predecessor, which is what the reader needs.
        for b in dangling:
            errors.append(
                f"{b.path.name}: previous_manifest_sha {b.previous_manifest_sha} matches no bundle in "
                f"the folder — the predecessor is missing (gap) or a file was altered"
            )
        if len(declared_roots) > 1:
            names = ", ".join(sorted(r.path.name for r in declared_roots))
            errors.append(
                f"{len(declared_roots)} bundles declare no previous_manifest_sha ({names}) — "
                f"a folder holding more than one chain start is not a single chain"
            )
        if not roots:
            errors.append("no chain root: every bundle chains to another (the links form a cycle)")
        errors.append(f"expected exactly one chain root, found {len(roots)} — the folder is not a single chain")
        # Without a unique root there is no defined order to walk; report what we have.
        return Result(ok=False, errors=errors, count=len(bundles))

    # Walk forward from the root, following previous_manifest_sha links (child.prev == parent.sha).
    children_by_prev: dict[str, list[Bundle]] = {}
    for b in bundles:
        if b.previous_manifest_sha:
            children_by_prev.setdefault(b.previous_manifest_sha, []).append(b)

    chain: list[Bundle] = []
    current: Bundle | None = roots[0]
    seen: set[str] = set()
    while current is not None:
        if current.sha256 in seen:
            errors.append(f"cycle detected at {current.path.name}")
            break
        seen.add(current.sha256)
        chain.append(current)
        nexts = children_by_prev.get(current.sha256, [])
        if len(nexts) > 1:
            names = ", ".join(sorted(n.path.name for n in nexts))
            errors.append(f"fork after {current.path.name}: {len(nexts)} bundles chain to it ({names})")
            break
        current = nexts[0] if nexts else None

    if len(chain) != len(bundles) and not any("fork" in e or "cycle" in e for e in errors):
        unreached = sorted(b.path.name for b in bundles if b.sha256 not in seen)
        errors.append(f"{len(unreached)} bundle(s) not part of the chain from the root: {', '.join(unreached)}")

    # Cursor monotonicity along the walked chain.
    for parent, child in zip(chain, chain[1:]):
        # The link itself (redundant with the walk, asserted explicitly for a clear message).
        if child.previous_manifest_sha != parent.sha256:
            errors.append(
                f"{child.path.name}: previous_manifest_sha {child.previous_manifest_sha} "
                f"does not equal sha256({parent.path.name}) = {parent.sha256}"
            )
        parent_after = _instant(parent.cursor_after)
        child_before = _instant(child.cursor_before)
        child_after = _instant(child.cursor_after)
        # cursor_before[n] must meet cursor_after[n-1] where both sides declare a watermark. A
        # parent that carried no rows (cursor_after null) leaves the boundary undefined — skip it
        # rather than invent a mismatch.
        if parent_after is not None and child_before is not None:
            if child_before != parent_after:
                errors.append(
                    f"{child.path.name}: cursor_before {child.cursor_before} != previous "
                    f"cursor_after {parent.cursor_after} — the window skipped or overlapped"
                )
        # cursor_after must never move backwards across the chain.
        if parent_after is not None and child_after is not None:
            if child_after < parent_after:
                errors.append(
                    f"{child.path.name}: cursor_after {child.cursor_after} is before previous "
                    f"cursor_after {parent.cursor_after} — the cursor moved backwards"
                )

    return Result(ok=not errors, order=[b.export_id for b in chain], errors=errors, count=len(bundles))


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Verify a folder of BADAN delta-export bundles chains intact.")
    parser.add_argument("folder", type=Path, help="folder containing the delta *.json bundles")
    parser.add_argument("--json", action="store_true", help="emit a machine-readable JSON result")
    args = parser.parse_args(argv)

    result = verify_folder(args.folder)

    if args.json:
        print(json.dumps({"ok": result.ok, "count": result.count, "order": result.order, "errors": result.errors}))
    elif result.ok:
        print(f"OK — {result.count} bundle(s) form an intact delta chain.")
        for i, export_id in enumerate(result.order):
            print(f"  [{i}] {export_id}")
    else:
        print(f"FAIL — chain did not verify ({result.count} bundle(s) inspected):", file=sys.stderr)
        for e in result.errors:
            print(f"  - {e}", file=sys.stderr)

    return 0 if result.ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
