#!/usr/bin/env bash
# Runs every input/memory (Member 1) testbench (10 unit + 1 subsystem) with Icarus Verilog.
# Logs go to hw/input_memory/simulation/logs/<testbench>.log; a summary is printed at the end.
# Exit status is non-zero if any testbench fails or does not print PASS.
#
# Usage: ./hw/input_memory/run_tests.sh        (from anywhere)

set -u
cd "$(dirname "$0")"

BUILD=$(mktemp -d)
trap 'rm -rf "$BUILD"' EXIT
mkdir -p simulation/logs

fail=0
summary=()

for tb in tb/tb_*.sv; do
    name=$(basename "$tb" .sv)
    if [ "$name" = "tb_input_memory_subsys" ]; then
        srcs=(rtl/*.sv)
    else
        srcs=("rtl/${name#tb_}.sv")
    fi

    log="simulation/logs/$name.log"
    if ! iverilog -g2012 -o "$BUILD/$name" "${srcs[@]}" "$tb" > "$log" 2>&1; then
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
