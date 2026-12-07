"""Generate deterministic golden reference test vectors for Member 3 modules."""

from __future__ import annotations

import random
from pathlib import Path

from quantization_reference import bias_add_ref, requantize_ref, to_signed, to_unsigned_hex
from pooling_reference import compute_gap_recip, gap_ref, pool2d_ref
from fc_reference import fc_layer_ref


INT32_MIN = -(1 << 31)
INT32_MAX = (1 << 31) - 1


def generate_bias_adder_vectors(out_path: Path, seed: int = 20261203) -> int:
    """Generate hex vectors: <acc_in_hex> <bias_in_hex> <exp_sat_hex> <exp_wrap_hex> <exp_err>."""
    rng = random.Random(seed)
    cases: list[tuple[int, int]] = [
        # Zero & identity
        (0, 0),
        (0, 12345),
        (0, -12345),
        (42, 0),
        (-42, 0),
        # Typical signed CNN accumulations + per-channel biases
        (1024, 256),
        (1024, -256),
        (-1024, 256),
        (-1024, -256),
        (-500, 500),
        # Exact non-overflow boundaries
        (INT32_MAX, 0),
        (INT32_MIN, 0),
        (INT32_MAX - 10, 10),
        (INT32_MIN + 10, -10),
        (INT32_MAX, INT32_MIN),
        (INT32_MAX, -INT32_MAX),
        # Positive overflow cases
        (INT32_MAX, 1),
        (INT32_MAX, INT32_MAX),
        (1_500_000_000, 1_500_000_000),
        # Negative overflow cases
        (INT32_MIN, -1),
        (INT32_MIN, INT32_MIN),
        (-1_500_000_000, -1_500_000_000),
    ]

    # Realistic CNN MAC range + full INT32 stress cases
    for _ in range(50):
        cases.append((rng.randint(-1_000_000, 1_000_000), rng.randint(-50_000, 50_000)))
    for _ in range(50):
        cases.append((rng.randint(INT32_MIN, INT32_MAX), rng.randint(INT32_MIN, INT32_MAX)))

    lines: list[str] = []
    for acc_in, bias_in in cases:
        sat_out, err = bias_add_ref(acc_in, bias_in, 32, 32, saturate=True)
        wrap_out, err_w = bias_add_ref(acc_in, bias_in, 32, 32, saturate=False)
        assert err == err_w
        lines.append(
            f"{to_unsigned_hex(acc_in, 32)} "
            f"{to_unsigned_hex(bias_in, 32)} "
            f"{to_unsigned_hex(sat_out, 32)} "
            f"{to_unsigned_hex(wrap_out, 32)} "
            f"{err}"
        )

    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return len(lines)


def generate_pooling_vectors(out_path: Path, seed: int = 20261203) -> int:
    """Generate test cases for pooling_unit.sv.

    Format:
      CASE <mode(0=max,1=avg)> <H> <W> <K> <S> <P> <out_H> <out_W>
      IN <H*W signed hex bytes>
      EXP <out_H*out_W signed hex bytes>
    """
    rng = random.Random(seed + 1)
    configs = [
        ("max", 4, 4, 2, 2, 0),
        ("avg", 4, 4, 2, 2, 0),
        ("max", 5, 5, 3, 1, 1),
        ("max", 5, 5, 2, 2, 0),
        ("avg", 6, 6, 3, 2, 1),
        ("max", 8, 8, 4, 2, 1),
    ]
    lines: list[str] = []
    for idx, (mode, h, w, k, s, p) in enumerate(configs):
        fmap = [[rng.randint(-128, 127) for _ in range(w)] for _ in range(h)]
        if idx == 0:
            # Ensure all-negative subwindow with -128 is exercised
            fmap[0][0], fmap[0][1], fmap[1][0], fmap[1][1] = -128, -90, -100, -120
        exp = pool2d_ref(fmap, k, s, p, mode=mode, avg_round=True)
        out_h, out_w = len(exp), len(exp[0])
        mode_bit = 0 if mode == "max" else 1
        lines.append(f"{mode_bit} {h} {w} {k} {s} {p} {out_h} {out_w}")
        in_flat = [to_unsigned_hex(v, 8) for row in fmap for v in row]
        exp_flat = [to_unsigned_hex(v, 8) for row in exp for v in row]
        lines.append(" ".join(in_flat))
        lines.append(" ".join(exp_flat))

    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return len(configs)


def generate_gap_vectors(out_path: Path, seed: int = 20261203) -> int:
    """Generate test cases for global_avg_pool.sv."""
    rng = random.Random(seed + 2)
    configs = [
        (1, 1, 3),   # 1x1x3 edge case (identity)
        (6, 6, 4),   # 6x6x4 typical final feature map
        (7, 5, 3),   # non-square 7x5x3
        (48, 48, 2), # max 48x48x2 extreme accumulation
    ]
    lines: list[str] = []
    for idx, (h, w, c) in enumerate(configs):
        mult, shift = compute_gap_recip(h * w, mult_bits=17)
        ch_data: list[list[int]] = []
        for ch in range(c):
            if idx == 3 and ch == 0:
                vals = [127] * (h * w)  # max positive stress
            elif idx == 3 and ch == 1:
                vals = [-128] * (h * w) # max negative stress
            elif idx == 1 and ch == 0:
                vals = [-128] * (h * w)
            elif idx == 1 and ch == 1:
                vals = [127] * (h * w)
            else:
                vals = [rng.randint(-128, 127) for _ in range(h * w)]
            ch_data.append(vals)
        exp = gap_ref(ch_data, mult, shift, data_bits=8)
        lines.append(f"{h} {w} {c} {mult} {shift}")
        lines.append(" ".join(to_unsigned_hex(v, 8) for ch_vals in ch_data for v in ch_vals))
        lines.append(" ".join(to_unsigned_hex(v, 8) for v in exp))

    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return len(configs)


def generate_requantizer_vectors(out_path: Path, seed: int = 20261203) -> int:
    """Generate hex vectors for requantizer.sv (modes 0=half-up, 1=nearest-even).

    Columns: <in_32h> <mult_32h> <shift_d> <zp_8h> <out0_8h> <sat0> <out1_8h> <sat1> <err>
    """
    rng = random.Random(seed + 3)
    q31_half = 1 << 30
    cases: list[tuple[int, int, int, int]] = [
        # Tie cases at +/- 0.5 and +/- 1.5 to verify round-half-up vs round-to-even
        (1, 1, 1, 0),    # +0.5 -> half-up: 1, even: 0
        (3, 1, 1, 0),    # +1.5 -> half-up: 2, even: 2
        (-1, 1, 1, 0),   # -0.5 -> half-up: 0, even: 0
        (-3, 1, 1, 0),   # -1.5 -> half-up: -1, even: -2
        (-5, 1, 2, 0),   # -1.25 -> both -1
        (-7, 1, 2, 0),   # -1.75 -> both -2
        # Zero & identity & zero-point offset
        (0, q31_half, 30, 0),
        (0, q31_half, 30, -12),
        (127, 1, 0, 0),
        (-128, 1, 0, 0),
        # Positive & negative saturation
        (100000, q31_half, 20, 0),
        (-100000, q31_half, 20, 0),
        (INT32_MAX, 0x7FFFFFFF, 31, 0),
        (INT32_MIN, 0x7FFFFFFF, 31, 0),
        # Zero-point causing saturation
        (120, 1, 0, 20),
        (-120, 1, 0, -20),
        # Invalid configs (mult <= 0 or shift >= 64)
        (100, 0, 10, 0),
        (100, -5, 10, 0),
    ]
    for _ in range(82):
        din = rng.randint(-500_000, 500_000)
        mult = rng.randint(100_000_000, 0x7FFFFFFF)
        sh = rng.randint(24, 42)
        zp = rng.randint(-20, 20)
        cases.append((din, mult, sh, zp))

    lines: list[str] = []
    for din, mult, sh, zp in cases:
        o0, s0, e0 = requantize_ref(din, mult, sh, zp, round_mode=0)
        o1, s1, e1 = requantize_ref(din, mult, sh, zp, round_mode=1)
        assert e0 == e1
        lines.append(
            f"{to_unsigned_hex(din, 32)} "
            f"{to_unsigned_hex(mult, 32)} "
            f"{sh} "
            f"{to_unsigned_hex(zp, 8)} "
            f"{to_unsigned_hex(o0, 8)} {s0} "
            f"{to_unsigned_hex(o1, 8)} {s1} {e0}"
        )
    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return len(lines)


def generate_fc_vectors(out_path: Path, seed: int = 20261203) -> int:
    """Generate FC layer golden vectors: IN_FEATURES=16, OUT_CLASSES=9."""
    rng = random.Random(seed + 4)
    in_feat = 16
    out_cls = 9
    features = [rng.randint(-128, 127) for _ in range(in_feat)]
    weights  = [[rng.randint(-128, 127) for _ in range(in_feat)] for _ in range(out_cls)]
    biases   = [rng.randint(-50_000, 50_000) for _ in range(out_cls)]
    scores, best_cls = fc_layer_ref(features, weights, biases)

    lines = [
        f"{in_feat} {out_cls} {best_cls}",
        " ".join(to_unsigned_hex(v, 8) for v in features),
        " ".join(to_unsigned_hex(w, 8) for row in weights for w in row),
        " ".join(to_unsigned_hex(b, 32) for b in biases),
        " ".join(to_unsigned_hex(s, 32) for s in scores),
    ]
    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return out_cls


def main() -> None:
    here = Path(__file__).resolve().parent
    n_bias = generate_bias_adder_vectors(here / "bias_adder_vectors.hex")
    n_pool = generate_pooling_vectors(here / "pooling_vectors.hex")
    n_gap  = generate_gap_vectors(here / "gap_vectors.hex")
    n_req  = generate_requantizer_vectors(here / "requantizer_vectors.hex")
    n_fc   = generate_fc_vectors(here / "fc_vectors.hex")
    print(f"Generated {n_bias} bias_adder vectors   -> {here / 'bias_adder_vectors.hex'}")
    print(f"Generated {n_pool} pooling_unit cases    -> {here / 'pooling_vectors.hex'}")
    print(f"Generated {n_gap} global_avg_pool cases  -> {here / 'gap_vectors.hex'}")
    print(f"Generated {n_req} requantizer vectors    -> {here / 'requantizer_vectors.hex'}")
    print(f"Generated {n_fc} FC class vectors        -> {here / 'fc_vectors.hex'}")


if __name__ == "__main__":
    main()
