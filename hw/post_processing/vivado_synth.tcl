# Non-project Vivado batch synthesis for Member 3 subsystem
set script_dir [file dirname [file normalize [info script]]]
set rtl_dir    [file join $script_dir "rtl"]
set rpt_dir    [file join $script_dir ".." ".." "reports" "post_processing"]
file mkdir $rpt_dir

set target_part "xc7z020clg400-1"
if {[llength [get_parts -quiet $target_part]] == 0} {
    set fallback [lindex [get_parts -quiet xc7a*tcsg325-1] 0]
    if {$fallback eq ""} {
        set fallback [lindex [get_parts -quiet xc7a*-1] 0]
    }
    puts "INFO: Part $target_part not installed; using installed 7-Series Artix-7 (-1) fallback: $fallback"
    set target_part $fallback
}
puts "SYNTH_TARGET_PART=$target_part"

read_verilog -sv [glob [file join $rtl_dir "*.sv"]]
synth_design -top member3_postprocess_top -part $target_part

create_clock -name clk -period 10.000 [get_ports clk]

report_utilization -hierarchical -file [file join $rpt_dir "vivado_utilization.rpt"]
report_utilization -file [file join $rpt_dir "vivado_utilization_summary.rpt"]
report_timing_summary -file [file join $rpt_dir "vivado_timing.rpt"]
report_drc -file [file join $rpt_dir "vivado_drc.rpt"]
