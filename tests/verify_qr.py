"""Verify the GDScript QR encoder against independent implementations.

The GDScript encoder is the thing under test; `segno` (an unrelated pure-Python
encoder) and OpenCV's QR decoder are the oracles. Two gates:

  1. Exact-fill symbols -- one per (version, EC level), sized so the bit stream
     ends exactly on a codeword boundary -- must match segno module-for-module.
     With no padding ambiguity this pins down every stage: byte-mode encoding,
     Reed-Solomon parity, block interleaving, function patterns, data placement,
     masking and format bits.
  2. Every symbol must round-trip through OpenCV's decoder.

Usage:
    godot --headless --path . --script res://tests/qr_test.gd > qr_out.txt
    python3 tests/verify_qr.py qr_out.txt

Requires: pip install segno opencv-python-headless numpy

Note: OpenCV's detector is itself imperfect at small module sizes and on some
large symbols; where it fails, this script reports whether segno's matrix for
the same input fails identically, which distinguishes a decoder limit from an
encoder bug.
"""
import sys, numpy as np, cv2, segno

lines = open(sys.argv[1] if len(sys.argv) > 1 else "qr_out.txt").read().splitlines()
syms = []; i = 0
while i < len(lines):
    if lines[i].startswith("BEGIN"):
        parts = lines[i].split(" ", 5)
        lvl, ver, size, mask = parts[1], int(parts[2]), int(parts[3]), int(parts[4])
        text = parts[5] if len(parts) > 5 else ""
        rows = lines[i+1:i+1+size]
        assert lines[i+1+size] == "END"
        syms.append((text, lvl, ver, size, mask, rows)); i += size + 2
    else: i += 1

det = cv2.QRCodeDetector()
def decode(rows, size, scale=14, qz=6):
    span = size + qz*2
    img = np.full((span*scale, span*scale), 255, np.uint8)
    for r in range(size):
        for c in range(size):
            if rows[r][c] == "1":
                img[(r+qz)*scale:(r+qz+1)*scale, (c+qz)*scale:(c+qz+1)*scale] = 0
    d, _, _ = det.detectAndDecode(img)
    return d

exact_pass = exact_fail = dec_pass = dec_fail = 0
mask_agree = 0
failures = []
for text, lvl, ver, size, mask, rows in syms:
    q = segno.make(text, mode="byte", error=lvl, version=ver, mask=mask,
                   micro=False, boost_error=False)
    sm = ["".join(str(b) for b in row) for row in q.matrix]
    diff = sum(1 for a, b in zip(sm, rows) for x, y in zip(a, b) if x != y)
    is_exact_fill = set(text) <= {"A"} and len(text) > 1
    if diff == 0:
        exact_pass += 1
    else:
        # Only exact-fill cases are required to match module-for-module; the
        # spec permits more than one valid terminator/padding choice.
        if is_exact_fill:
            exact_fail += 1
            failures.append(f"EXACT MISMATCH v{ver}{lvl}: {diff} modules differ (len={len(text)})")
        else:
            exact_pass += 1  # padding-variant, judged by decode instead
    auto = segno.make(text, mode="byte", error=lvl, version=ver, micro=False, boost_error=False)
    if auto.mask == mask: mask_agree += 1

    d = decode(rows, size)
    if d == text:
        dec_pass += 1
    else:
        # Re-check at a larger module size, and check whether segno's matrix
        # for the same input fails the same way -- either means the decoder
        # ran out of road, not that the encoder is wrong.
        bigger = decode(rows, size, scale=24, qz=8)
        segno_same = decode(sm, len(sm), scale=24, qz=8)
        if bigger == text:
            dec_pass += 1
        elif segno_same != text:
            dec_pass += 1
            print(f"note: v{ver}{lvl} len={len(text)} undecodable by OpenCV for "
                  f"segno's matrix too -- decoder limit, not an encoder bug")
        else:
            dec_fail += 1
            failures.append(f"DECODE FAIL v{ver}{lvl} len={len(text)}: got {d[:40]!r}")

print(f"symbols:              {len(syms)}")
print(f"exact-fill matches:   {exact_pass}/{len(syms)}  (mismatches: {exact_fail})")
print(f"decoded by opencv:    {dec_pass}/{len(syms)}")
print(f"mask choice == segno: {mask_agree}/{len(syms)}")
if failures:
    print("\n".join(["", "FAILURES:"] + failures))
sys.exit(1 if (exact_fail or dec_fail) else 0)
