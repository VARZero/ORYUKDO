# Run in the simulation output directory.
set root [file normalize [file join [file dirname [info script]] ..]]
read_verilog -sv $root/rtl/oryukdo_branch_recovery.sv
synth_design -top oryukdo_branch_recovery -part xc7a200tfbg484-2 -mode out_of_context
write_verilog -force -mode funcsim checkpoint_netlist.v
