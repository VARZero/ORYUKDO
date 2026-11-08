set root [file normalize [file join [file dirname [info script]] ..]]
set out [file normalize [lindex $argv 0]]
file mkdir $out
cd $out
set_param general.maxThreads 4
set part xc7a200tfbg484-2
if {[llength [get_parts -quiet $part]] != 1} {error "PZ-A7200T-SOM part unavailable"}
create_project -in_memory -part $part
set f [open $root/rtl/sources_gen3.f]
foreach path [split [string trim [read $f]] "\n"] {read_verilog -sv [file join $root [string trim $path]]}
close $f
set f [open clk.xdc w]
puts $f {create_clock -name clk -period 20.000 [get_ports clk]}
close $f
read_xdc clk.xdc
synth_design -top oryukdo_gen3_scheduler -mode out_of_context -part $part
set_property HD.CLK_SRC BUFGCTRL_X0Y16 [get_ports clk]
foreach stage {synth opt placed routed} {
    switch $stage { opt {opt_design} placed {place_design; phys_opt_design} routed {
        route_design
        if {[get_property SLACK [get_timing_paths -max_paths 1]] < 0} {
            phys_opt_design -directive AggressiveExplore
            route_design
        }
    } }
    report_utilization -file ${stage}_utilization.rpt
    report_utilization -hierarchical -file ${stage}_hierarchy.rpt
    report_timing_summary -delay_type min_max -report_unconstrained -file ${stage}_timing_summary.rpt
    report_timing -max_paths 10 -file ${stage}_paths.rpt
    write_checkpoint -force ${stage}.dcp
}
source [file join $root scripts check_routed.tcl]
