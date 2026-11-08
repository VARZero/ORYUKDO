# Audit the physical netlist, independently of DRC message display limits.
# Usage: vivado -mode batch -source audit_reset.tcl -tclargs path/to/routed.dcp
set checkpoint [file normalize [lindex $argv 0]]
open_checkpoint $checkpoint
cd [file dirname $checkpoint]
set rams [get_cells -hierarchical -filter {REF_NAME =~ RAMB*}]
set async [get_cells -quiet -hierarchical -filter {REF_NAME =~ FDCE* || REF_NAME =~ FDPE* || REF_NAME =~ FDCPE*}]
set origins [get_pins -of_objects $async -filter {DIRECTION == OUT}]
set ends [all_fanout -quiet -flat -endpoints_only -trace_arcs all -from $origins]
set ram_inputs [get_pins -of_objects $rams -filter {DIRECTION == IN}]
set reachable [dict create]
foreach pin $ends {dict set reachable $pin 1}
set hit 0
set result [open reset_fanout.tsv w]
puts $result "async_ff_count	[llength $async]"
puts $result "bram_primitives	[llength $rams]"
puts $result "bram_input_pins	[llength $ram_inputs]"
foreach pin $ram_inputs {
    if {[dict exists $reachable $pin]} {puts $result "reachable_ram_input	$pin"; incr hit}
}
set pin_ends [all_fanout -flat -endpoints_only -trace_arcs all -from [get_ports reset_n]]
puts $result "reset_pin_endpoints\t[llength $pin_ends]"
if {[llength $pin_ends] <= 32} {
    foreach pin $pin_ends {puts $result "reset_pin_endpoint\t$pin"}
}
puts $result "async_to_bram_inputs	$hit"
close $result

# OOC output ports do not have package I/O buffers. Classify the nets Vivado
# associates with RTSTAT-10 by looking up port connectivity in the netlist.
report_drc -checks RTSTAT-10 -name no_load_check -file routed_noload_drc.rpt
set violations [get_drc_violations -quiet -name no_load_check]
set output_ports [dict create]
foreach port [get_ports -filter {DIRECTION == OUT}] {
    set net [get_nets -quiet -of_objects $port]
    if {[llength $net]} {dict lappend output_ports [get_property PARENT $net] $port}
}
set result [open noload_connectivity.tsv w]
puts $result "net	ooc_output_port"
foreach net [get_nets -quiet -of_objects $violations] {
    set parent [get_property PARENT $net]
    if {[dict exists $output_ports $parent]} {
        puts $result "$net	[dict get $output_ports $parent]"
    } else {
        puts $result "$net	(no top output)"
    }
}
close $result
