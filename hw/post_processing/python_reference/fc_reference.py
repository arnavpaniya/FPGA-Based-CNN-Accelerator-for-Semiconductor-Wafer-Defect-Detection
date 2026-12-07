"""Golden reference for the Fully Connected layer, argmax, and class output."""

from __future__ import annotations

from quantization_reference import to_signed


def fc_neuron_ref(
    features: list[int],
    weights: list[int],
    bias: int,
    acc_bits: int = 32,
    saturate: bool = True,
) -> tuple[int, int]:
    """Reference signed MAC for one FC neuron: Y = sum(X[i]*W[i]) + bias.

    Matches fc_mac.sv saturation and sticky overflow behavior.
    """
    acc_min = -(1 << (acc_bits - 1))
    acc_max = (1 << (acc_bits - 1)) - 1
    acc = to_signed(bias, acc_bits)
    ovf = 0

    for x, w in zip(features, weights):
        xs = to_signed(x, 8)
        ws = to_signed(w, 8)
        raw = acc + xs * ws
        if raw > acc_max or raw < acc_min:
            ovf = 1
            if saturate:
                acc = acc_max if raw > acc_max else acc_min
            else:
                acc = to_signed(raw, acc_bits)
        else:
            acc = raw

    return acc, ovf


def fc_layer_ref(
    features: list[int],
    weight_matrix: list[list[int]],
    biases: list[int],
) -> tuple[list[int], int]:
    """Compute all class scores and argmax index (lowest index wins ties)."""
    scores: list[int] = []
    for weights, bias in zip(weight_matrix, biases):
        score, _ = fc_neuron_ref(features, weights, bias)
        scores.append(score)

    best_idx = 0
    best_val = scores[0]
    for idx, val in enumerate(scores[1:], start=1):
        if val > best_val:
            best_val = val
            best_idx = idx
    return scores, best_idx
