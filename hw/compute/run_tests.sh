#!/usr/bin/env bash
# Runs every compute (Member 2) testbench with Icarus Verilog.
# The memory-integration testbenches also compile the real input/memory RTL.
# Logs go to hw/compute/simulation/logs/<testbench>.log; a summary is printed at the end.
# Exit status is non-zero if any testbench fails.
#
# Usage: ./hw/compute/run_tests.sh        (from anywhere)

set -u
cd "$(dirname "$0")"

BUILD=$(mktemp -d)
trap 'rm -rf "$BUILD"' EXIT
mkdir -p simulation/logs

MEM_RTL=(../input_memory/rtl/line_buffer.sv ../input_memory/rtl/weight_buffer.sv ../input_memory/rtl/feature_map_buffer.sv)

fail=0
summary=()

for tb in tb/tb_*.sv; do
    name=$(basename "$tb" .sv)
    srcs=(rtl/*.sv)
    case "$name" in
        tb_depthwise_memory_integration|tb_pointwise_memory_scheduler)
            srcs+=("${MEM_RTL[@]}")
            ;;
    esac

    log="simulation/logs/$name.log"
    if ! iverilog -g2012 -s "$name" -o "$BUILD/$name" "${srcs[@]}" "$tb" > "$log" 2>&1; then
        summary+=("COMPILE-FAIL  $name")
        fail=1
        continue
    fi
    if ! vvp -n "$BUILD/$name" >> "$log" 2>&1; then
        fail=1
    fi
    result=$(grep -E '^(PASS|FAIL)' "$log" | tail -1)
    [ -z "$result" ] && result="FAIL: $name (no result line)"
    [[ "$result" == PASS* ]] || fail=1
    summary+=("$result")
done

echo "Icarus: $(iverilog -V 2>&1 | head -1)"
printf '%s\n' "${summary[@]}"
exit $fail
