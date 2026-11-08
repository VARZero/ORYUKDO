param([string]$VivadoBin="D:/Xilinx2202/Vivado/2022.2/bin")
$ErrorActionPreference="Stop"
$root=(Resolve-Path "$PSScriptRoot/..").Path
$out=New-Item -Force -ItemType Directory "$root/logs/checkpoint-netlist"
Push-Location $out
try {
    & "$VivadoBin/vivado.bat" -mode batch -source "$root/scripts/checkpoint_netlist.tcl" -log synth.log -nojournal
    if($LASTEXITCODE){throw "Checkpoint synthesis failed"}
    & "$VivadoBin/xvlog.bat" checkpoint_netlist.v "$VivadoBin/../data/verilog/src/glbl.v" --log netlist_compile.log
    if($LASTEXITCODE){throw "Netlist compile failed"}
    & "$VivadoBin/xvlog.bat" --sv -d CHECKPOINT_NETLIST "$root/tests/tb_branch_recovery.sv" --log test_compile.log
    if($LASTEXITCODE){throw "Test compile failed"}
    & "$VivadoBin/xelab.bat" -L unisims_ver -L unimacro_ver tb_branch_recovery glbl -s cp_gate --log elaborate.log
    if($LASTEXITCODE){throw "Netlist elaboration failed"}
    & "$VivadoBin/xsim.bat" cp_gate -runall --log run.log
    if($LASTEXITCODE -or !(Select-String -Quiet -Path run.log -Pattern "^PASS ")){throw "Netlist simulation failed"}
} finally { Pop-Location }
