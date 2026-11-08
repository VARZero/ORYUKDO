#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p logs
ulimit -c 0
build_dir="${BUILD_DIR:-/tmp/ory_gen3_sim}"
verilator --version > logs/verilator-version.log
verilator --lint-only --top-module oryukdo_gen3_scheduler -f rtl/sources_gen3.f >logs/lint.log 2>&1
for width in 2 4; do
    verilator --lint-only --top-module oryukdo_gen3_scheduler "-GSTRUCT_DECODE_NEW_INST=$width" -GSTRUCT_EX_BRANCH=2 -GSTRUCT_FLOW_WINDOWS=5 -f rtl/sources_gen3.f >"logs/lint-d$width.log" 2>&1
done
verilator --binary -j 6 --timing --assert --Mdir "$build_dir" --top-module tb_gen3 -Wno-PINMISSING -f rtl/sources_gen3.f tests/tb_gen3.sv > logs/gen3-build.log 2>&1
"$build_dir/Vtb_gen3" +warm_reset +goal=2000 >logs/warm-reset.log 2>&1
grep '^PASS .*warm_resets=3' logs/warm-reset.log
for seed in 91 6101 721 20261106; do
    "$build_dir/Vtb_gen3" "+seed=$seed" "+goal=${GOAL:-5000}" >"logs/gen3-$seed.log" 2>&1
    cat "logs/gen3-$seed.log"
done
"$build_dir/Vtb_gen3" +seed=70103 +goal=25000 >logs/long-stress.log 2>&1
cat logs/long-stress.log
for scenario in 1 2 3 4; do
    "$build_dir/Vtb_gen3" "+scenario=$scenario" "+goal=1000" >"logs/scenario-$scenario.log" 2>&1
    cat "logs/scenario-$scenario.log"
done
verilator --binary --timing --assert --Mdir "${build_dir}_cp" --top-module tb_branch_recovery rtl/oryukdo_branch_recovery.sv tests/tb_branch_recovery.sv >logs/checkpoint-build.log 2>&1
"${build_dir}_cp/Vtb_branch_recovery" >logs/checkpoint-test.log

verilator --binary -j 6 --timing --assert --Mdir "${build_dir}_custom" --top-module tb_gen3 "-GCUSTOM=1'b1" -Wno-PINMISSING -f rtl/sources_gen3.f tests/tb_gen3.sv >logs/custom-build.log 2>&1
"${build_dir}_custom/Vtb_gen3" +goal=1000 >logs/custom-test.log
cat logs/custom-test.log

verilator --binary --timing --assert --Mdir "${build_dir}_protocol" --top-module tb_protocols rtl/oryukdo_recovery_boundary.sv rtl/oryukdo_sidefx_commit_bridge.sv tests/tb_protocols.sv >logs/protocol-build.log 2>&1
"${build_dir}_protocol/Vtb_protocols" >logs/protocol-test.log
cat logs/protocol-test.log
