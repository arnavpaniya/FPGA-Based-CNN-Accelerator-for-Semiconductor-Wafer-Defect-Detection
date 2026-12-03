"""Golden fixed-point arithmetic reference for Member 3 post-processing modules.

Currently provides:
  - bias_add_ref: exact signed addition with configurable width and saturation.

Requantization and activation reference functions will be added as their
corresponding RTL modules are implemented and verified.
"""

from __future__ import annotations


def to_signed(val: int, bits: int) -> int:
    """Wrap an integer into signed two's-complement range [-2^(bits-1), 2^(bits-1)-1]."""
    mask = (1 << bits) - 1
    val &= mask
    sign_bit = 1 << (bits - 1)
    if val & sign_bit:
        return val - (1 << bits)
    return val


def to_unsigned_hex(val: int, bits: int) -> str:
    """Format a signed or unsigned integer as zero-padded hex of `bits` width."""
    mask = (1 << bits) - 1
    nibbles = (bits + 3) // 4
    return f"{val & mask:0{nibbles}x}"


def bias_add_ref(
    acc_in: int,
    bias_in: int,
    acc_bits: int = 32,
    bias_bits: int = 32,
    saturate: bool = True,
) -> tuple[int, int]:
    """Reference model matching bias_adder.sv.

    Returns:
        (bias_out, error_flag) where error_flag is 1 iff signed overflow occurred.
    """
    acc_s = to_signed(acc_in, acc_bits)
    bias_s = to_signed(bias_in, bias_bits)
    raw_sum = acc_s + bias_s

    out_min = -(1 << (acc_bits - 1))
    out_max = (1 << (acc_bits - 1)) - 1
    overflow = 1 if (raw_sum > out_max or raw_sum < out_min) else 0

    if saturate:
        if raw_sum > out_max:
            out_val = out_max
        elif raw_sum < out_min:
            out_val = out_min
        else:
            out_val = raw_sum
    else:
        out_val = to_signed(raw_sum, acc_bits)

    return out_val, overflow
