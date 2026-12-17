# W2 ownership guard trust anchor

`tools/check_ownership.py` accepts a reservation only after the exact manifest
bytes match `--expected-manifest-sha256`. The expected value must be copied from
the manager's independently recorded Issue #1 comment #7813239799. A hash,
authority string, or trust decision obtained from the worker checkout is not an
anchor. The digest is checked before the manifest is decoded or its grants are
used.

## Active reservation

From the repository root, the manager supplies the externally recorded digest:

```sh
python3 tools/check_ownership.py \
  --manifest docs/ownership/D01-S03.json \
  --expected-manifest-sha256 c6e3cc5f8ef9429c25cbcb8da403c36f7bee3e42a712bc0772b87c7f03d5ba6c \
  --worker W2 --expected-workers W1 W2 \
  --stage D01 --session S03 \
  --baseline 793b880ebb5b4aae9f651ed92af3d85ca4b7a239 \
  --range-base 8b2b015cc8a0456b8084e7c98775933311dfb7fb
```

The command fails closed if the anchor is absent, malformed, or differs from the
manifest bytes. Keep the digest sourced from the manager's issue record; do not
replace it with a digest calculated from the checkout being audited.

## Historical audit

After expiry, the manager may use the same independently recorded digest for
recordkeeping by adding `--historical-audit` to the active invocation. The guard
prints `AUDIT ONLY`; this mode does not authorize edits. For a historical
reservation whose bytes differ from the current file, pass the digest recorded
externally for those exact historical bytes and point `--manifest` at that
immutable historical copy. A locally calculated digest is not sufficient.

## Authored fixture coverage

`tools/tests/fixtures/trusted-reservation.json` is a static, future-dated valid
reservation with a fixed digest, so its active positive case remains repeatable
after the live reservation expires. `tools/tests/test_ownership_manifest_anchor.py`
also checks the live reservation against the manager's Issue #7813239799 digest
in historical mode, plus missing and incorrect anchors, tampering/self-grant,
and an expired fixture accepted only in historical audit mode. These cases are
fixtures only and were not run during S03.
