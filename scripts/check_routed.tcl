# Source after routing, or pass a completed routed checkpoint in batch mode.
if {[file extension [lindex $argv 0]] eq ".dcp"} {
    set checkpoint [file normalize [lindex $argv 0]]
    open_checkpoint $checkpoint
    cd [file dirname $checkpoint]
}
report_route_status -file routed_status.rpt
report_drc -file routed_drc.rpt

set bram_checks [get_drc_checks {REQP-1839 REQP-1840}]
if {[llength $bram_checks] != 2} {error "Missing Artix-7 BRAM DRC rules"}
report_drc -checks $bram_checks -name bram_reset_check -file routed_bram_drc.rpt
set violations [get_drc_violations -quiet -name bram_reset_check]
if {[llength $violations]} {error "BRAM asynchronous control DRC failed: $violations"}

set setup [get_property SLACK [get_timing_paths -delay_type max -max_paths 1]]
set hold [get_property SLACK [get_timing_paths -delay_type min -max_paths 1]]
set file [open timing_verdict.txt w]
puts $file "Part [get_property PART [current_design]], OOC internal clock 20 ns, post-route setup $setup ns, hold $hold ns"
close $file
if {$setup < 0 || $hold < 0} {error "Post-route timing violation"}
