# MEMBER 3 — ARITHMETIC & QUANTIZATION SPECIFICATION
## FPGA-Based CNN Accelerator for Semiconductor Wafer Defect Detection

**Status:** Verified against Member 3 Python Golden Reference (`python_reference/`) and RTL (`rtl/`)  
**Pending:** Exported PyTorch `.pth`/`.pt` quantization metadata (multipliers, shifts, zero-points, rounding mode)

---

## 1. Signedness & Representation Rules

All neural-network operands in Member 3 use explicit two's-complement `signed` arithmetic:

| Signal Domain | Default Width | Signedness | Range |
|---|---:|---|---|
| Feature activations (`data_in`, `data_out`, `feat_rd_data`) | 8-bit (`INT8`) | Signed | $[-128, +127]$ |
| FC weights (`weight_in`) | 8-bit (`INT8`) | Signed | $[-128, +127]$ |
| Convolution accumulation (`acc_in`, `bias_out`) | 32-bit (`INT32`) | Signed | $[-2^{31}, 2^{31}-1]$ |
| Per-channel bias (`bias_in`) | 32-bit (`INT32`) | Signed | $[-2^{31}, 2^{31}-1]$ |
| Requantizer multiplier (`mult_val`) | 32-bit (`INT32`) | Signed ($M > 0$) | $[1, 2^{31}-1]$ |
| Requantizer shift (`shift_amt`) | 6-bit | Unsigned | $[0, 63]$ |
| GAP reciprocal multiplier (`inv_hw_mult`) | 17-bit | Unsigned | $[1, 2^{17}-1]$ |
| Classifier scores (`class_scores`) | 32-bit (`INT32`) | Signed | $[-2^{31}, 2^{31}-1]$ |

---

## 2. Module-by-Module Exact Arithmetic

### 2.1 `bias_adder.sv`
- Sign-extends `acc_in` (`ACC_W`) and `bias_in` (`BIAS_W`) to `SUM_W = max(ACC_W, BIAS_W) + 1` (33 bits).
- Computes $S = \text{sext}(\text{acc\_in}) + \text{sext}(\text{bias\_in})$.
- Overflow condition: $(S > 2^{\text{ACC\_W}-1}-1) \lor (S < -2^{\text{ACC\_W}-1})$.
- When `SATURATE = 1`: clamps $S$ to $[-2^{31}, 2^{31}-1]$ and asserts `error` on overflow. When `SATURATE = 0`: truncates to lower `ACC_W` bits while still asserting `error`.

### 2.2 `requantizer.sv`
Three-stage pipelined fixed-point rescaling:
1. **Stage 1 (Exact Signed Product):** $P = \text{data\_in} \times \text{mult\_val}$ at `PROD_W = IN_W + MULT_W` (64 bits). Flags `error` if `mult_val <= 0` or `shift_amt >= PROD_W`.
2. **Stage 2 (Rounding + Arithmetic Right Shift):**
   Let $q = P \ggg s$ (floor division by $2^s$), $r = P \ \& \ (2^s - 1)$, $h = 2^{s-1}$ (for $s > 0$):
   - `ROUND_MODE == 0` (**Round Half Up**): $q + \mathbb{I}(r \ge h)$
   - `ROUND_MODE == 1` (**Round Half to Even**): $q + \mathbb{I}(r > h \lor (r == h \land q[0] == 1))$
   - `ROUND_MODE == 2` (**Floor / Truncate**): $q$
3. **Stage 3 (Zero-Point + Signed Saturation):**
   $Z = \text{shifted} + \text{sext}(\text{out\_zp})$, clamped to $[-128, +127]$ (`sat_flag = 1` when clamped).

### 2.3 `relu_unit.sv`
- Symmetric (`USE_ZP = 0`): $\text{data\_out} = (x < 0) \ ? \ 0 : x$.
- Asymmetric (`USE_ZP = 1`): $\text{data\_out} = (x < \text{zero\_point}) \ ? \ \text{zero\_point} : x$.

### 2.4 `pooling_unit.sv`
- Padding cells outside $[0, H) \times [0, W)$ are **excluded** (`in_bounds` mask).
- **Max Pool (`pool_mode = 0`):** Initializes `max_q` on the first in-bounds element (`vcnt_q == 0`), avoiding errors when all elements are `-128`.
- **Avg Pool (`pool_mode = 1`):** Accumulates in-bounds elements in `SUM_W = DATA_W + 9` bits and divides by exact in-bounds element count `vcnt_q` using a sign-magnitude sequential restoring divider (`AVG_ROUND = 1` adds $\lfloor \text{vcnt}/2 \rfloor$ to $|S|$ before dividing, then restores sign).

### 2.5 `global_avg_pool.sv`
- Accumulates $H \times W$ signed `INT8` elements per channel in `ACC_W = 20` bits (exact for up to $48 \times 48 = 2304$ elements without overflow).
- Scales via 17-bit unsigned reciprocal multiplier (`18`-bit signed DSP48E1 B-port):
  $$y = \text{clamp}\!\left(\left(\text{acc} \cdot \text{inv\_hw\_mult} + 2^{\text{shift}-1}\right) \ggg \text{inv\_hw\_shift},\ -128,\ +127\right)$$

### 2.6 `fc_mac.sv` & `argmax_unit.sv`
- `fc_mac`: Exact `INT8 * INT8 -> INT16` summed into `INT32` accumulator initialized to `bias_in` (`load_bias = 1`), with signed saturation and sticky `overflow` flag.
- `argmax_unit`: Initializes `max_score` unconditionally at class index `0`, compares subsequent classes via strict signed `$signed(score_in) > $signed(max_score)`. On exact ties, the **lowest class index** deterministically wins.
