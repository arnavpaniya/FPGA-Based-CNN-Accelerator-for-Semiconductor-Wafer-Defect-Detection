"""Generate deterministic golden reference test vectors for Member 3 modules."""

from __future__ import annotations

import random
from pathlib import Path

from quantization_reference import bias_add_ref, to_unsigned_hex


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


def main() -> None:
    here = Path(__file__).resolve().parent
    n_bias = generate_bias_adder_vectors(here / "bias_adder_vectors.hex")
    print(f"Generated {n_bias} bias_adder vectors -> {here / 'bias_adder_vectors.hex'}")


if __name__ == "__main__":
    main()
