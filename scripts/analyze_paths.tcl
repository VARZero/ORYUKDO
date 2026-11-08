# Usage: vivado -mode batch -source analyze_paths.tcl -tclargs path/to/routed.dcp
set dcp [file normalize [lindex $argv 0]]
open_checkpoint $dcp
cd [file dirname $dcp]
set summary [open module_paths.tsv w]
puts $summary "module\tscope\tWNS_ns\tdatapath_ns\tlogic_levels\tfrom\tto"
proc record_path {unit scope path} {
    global summary
    if {![llength $path]} {puts $summary "$unit\t$scope\tno path"; return}
    set fields [list $unit $scope]
    foreach prop {SLACK DATAPATH_DELAY LOGIC_LEVELS STARTPOINT_PIN ENDPOINT_PIN} {
        lappend fields [get_property $prop [lindex $path 0]]
    }
    puts $summary [join $fields "\t"]
}
foreach {unit pattern} {
    NEL U_NEW_ENTRY_LOGIC/* PRM U_PHYSICAL_REGISTER_MAPPER/*
    IST U_INSTRUCTION_STATE_TABLE/* RS U_READY_STATION/*
    FCL U_FLOW_CONTROL_LOGIC/* FDU *U_FDU/* LSQ *U_LSQ/*
    checkpoint *U_BRANCH_RECOVERY/* commit *U_COMMIT/* recovery *U_RECOVERY_ARB/*
} {
    set cells [get_cells -quiet -hier -filter "IS_SEQUENTIAL == 1 && NAME =~ $pattern"]
    if {[llength $cells]} {
        record_path $unit from [get_timing_paths -quiet -from $cells -max_paths 1]
        record_path $unit to [get_timing_paths -quiet -to $cells -max_paths 1]
    } else {puts $summary "$unit\tno preserved register"}
}
foreach {unit pattern} {issue_guard *U_ORYUKDO_ISSUE_GUARD/* result_guard *U_ORYUKDO_RESULT_GUARD/*} {
    set pins [get_pins -quiet -hier -filter "IS_LEAF == 0 && DIRECTION == OUT && NAME =~ $pattern"]
    if {[llength $pins]} {record_path $unit through [get_timing_paths -quiet -through $pins -max_paths 1]} else {
        puts $summary "$unit\tboundary optimized into adjoining logic"
    }
}
close $summary
report_clock_utilization -file routed_clock_utilization.rpt
check_timing -verbose -file routed_check_timing.rpt

