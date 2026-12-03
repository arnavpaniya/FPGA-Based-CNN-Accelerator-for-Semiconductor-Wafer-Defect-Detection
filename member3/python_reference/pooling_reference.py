"""Golden reference for 2D spatial pooling and global average pooling."""

from __future__ import annotations


def pool2d_ref(
    fmap: list[list[int]],
    kernel: int,
    stride: int,
    pad: int,
    mode: str = "max",
    avg_round: bool = True,
) -> list[list[int]]:
    """Reference 2D pooling matching pooling_unit.sv.

    Args:
        fmap: 2D signed INT8 feature map [H][W].
        kernel: Pooling window size K.
        stride: Pooling stride S.
        pad: Symmetric border padding P (count_include_pad=False).
        mode: 'max' or 'avg'.
        avg_round: If True, round half away from zero; else truncate toward zero.
    """
    h = len(fmap)
    w = len(fmap[0])
    out_h = (h + 2 * pad - kernel) // stride + 1
    out_w = (w + 2 * pad - kernel) // stride + 1

    out: list[list[int]] = []
    for orow in range(out_h):
        row_vals: list[int] = []
        top_r = orow * stride
        for ocol in range(out_w):
            left_c = ocol * stride
            vals: list[int] = []
            for dr in range(kernel):
                for dc in range(kernel):
                    rr = top_r + dr - pad
                    cc = left_c + dc - pad
                    if 0 <= rr < h and 0 <= cc < w:
                        vals.append(fmap[rr][cc])
            assert len(vals) > 0, "Window completely outside feature map"
            if mode == "max":
                row_vals.append(max(vals))
            elif mode == "avg":
                s = sum(vals)
                cnt = len(vals)
                neg = s < 0
                abs_s = -s if neg else s
                q = (abs_s + (cnt // 2)) // cnt if avg_round else abs_s // cnt
                row_vals.append(-q if neg else q)
            else:
                raise ValueError(f"Unsupported pooling mode: {mode}")
        out.append(row_vals)
    return out


def compute_gap_recip(hw: int, mult_bits: int = 17) -> tuple[int, int]:
    """Compute (inv_hw_mult, inv_hw_shift) fitting in `mult_bits` unsigned."""
    max_mult = (1 << mult_bits) - 1
    shift = hw.bit_length() + mult_bits - 2
    mult = round((1 << shift) / hw)
    while mult > max_mult and shift > 0:
        shift -= 1
        mult = round((1 << shift) / hw)
    return mult, shift


def gap_ref(
    channels: list[list[int]],
    inv_hw_mult: int,
    inv_hw_shift: int,
    data_bits: int = 8,
) -> list[int]:
    """Bit-exact reference matching global_avg_pool.sv."""
    out_min = -(1 << (data_bits - 1))
    out_max = (1 << (data_bits - 1)) - 1
    round_off = (1 << (inv_hw_shift - 1)) if inv_hw_shift > 0 else 0
    res: list[int] = []
    for ch_vals in channels:
        acc = sum(ch_vals)
        prod = acc * inv_hw_mult
        shifted = (prod + round_off) >> inv_hw_shift
        if shifted > out_max:
            shifted = out_max
        elif shifted < out_min:
            shifted = out_min
        res.append(shifted)
    return res
