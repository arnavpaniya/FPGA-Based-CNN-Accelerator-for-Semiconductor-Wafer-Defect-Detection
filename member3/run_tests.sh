#!/usr/bin/env bash
# Runs all Member 3 testbenches (10 unit + 1 integration) with Icarus Verilog (-g2012).
# Logs go to member3/simulation/logs/<tb>_iverilog.log.

set -u
cd "$(dirname "$0")"

mkdir -p simulation/logs simulation/waveforms simulation/test_results
BUILD=$(mktemp -d)
trap 'rm -rf "$BUILD"' EXIT

python3 python_reference/generate_test_vectors.py || python python_reference/generate_test_vectors.py

fail=0
summary=()

for tb in testbench/tb_*.sv; do
    name=$(basename "$tb" .sv)
    case "$name" in
        tb_activation_unit)
            srcs=(rtl/relu_unit.sv rtl/activation_unit.sv)
            ;;
        tb_fc_controller)
            srcs=(rtl/fc_mac.sv rtl/fc_controller.sv)
            ;;
        tb_member3_postprocess_top)
            srcs=(rtl/*.sv)
            ;;
        *)
            srcs=("rtl/${name#tb_}.sv")
            ;;
    esac

    log="simulation/logs/${name}_iverilog.log"
    if ! iverilog -g2012 -Wall -o "$BUILD/$name" "${srcs[@]}" "$tb" > "$log" 2>&1; then
        summary+=("COMPILE-FAIL  $name")
        fail=1
        continue
    fi
    vvp -n "$BUILD/$name" >> "$log" 2>&1
    result=$(grep -E '^(PASS|FAIL):' "$log" | tail -1)
    [ -z "$result" ] && result="FAIL: $name (no result line)"
    [[ "$result" == PASS:* ]] || fail=1
    summary+=("$result")
done

echo "Icarus: $(iverilog -V 2>&1 | head -1)"
printf '%s\n' "${summary[@]}"
exit $fail
