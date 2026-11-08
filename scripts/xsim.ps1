param([string]$VivadoBin="D:/Xilinx2202/Vivado/2022.2/bin")
$ErrorActionPreference="Stop"
$root=(Resolve-Path "$PSScriptRoot/..").Path
$out=New-Item -Force -ItemType Directory "$root/logs/xsim"
function Test-Pass([string]$Log, [string]$Pattern) {
    (Select-String -Quiet -Path $Log -Pattern $Pattern) -and
        !(Select-String -Quiet -Path $Log -Pattern "^(Fatal|Error):")
}
Push-Location $out
try {
    $sources=@(Get-Content "$root/rtl/sources_gen3.f" | ForEach-Object { Join-Path $root $_ })
    & "$VivadoBin/xvlog.bat" --sv @sources "$root/tests/tb_gen3.sv" "$root/tests/tb_branch_recovery.sv" "$root/tests/tb_protocols.sv" --log compile.log
    if($LASTEXITCODE){throw "xvlog failed"}
    foreach($top in @("tb_branch_recovery","tb_protocols","tb_gen3")){
        & "$VivadoBin/xelab.bat" $top -debug typical -s $top --log "$top-elaborate.log"
        if($LASTEXITCODE){throw "xelab failed for $top"}
        & "$VivadoBin/xsim.bat" $top -runall --log "$top-run.log"
        if($LASTEXITCODE -or !(Test-Pass "$top-run.log" "^PASS ")){throw "Simulation failed for $top"}
    }
    & "$VivadoBin/xsim.bat" tb_gen3 -testplusarg warm_reset -runall --log tb_gen3-reset.log
    if($LASTEXITCODE -or !(Test-Pass tb_gen3-reset.log "^PASS .*warm_resets=3")){throw "Warm reset regression failed"}
    foreach($scenario in 3,4){
        $log="tb_gen3-collision-$scenario.log"
        $flag=if($scenario -eq 3){"older_fault"}else{"older_branch"}
        & "$VivadoBin/xsim.bat" tb_gen3 -testplusarg $flag -runall --log $log
        if($LASTEXITCODE -or !(Test-Pass $log "^PASS .*triple_collisions=1")){throw "Collision test $scenario failed"}
    }
} finally { Pop-Location }
