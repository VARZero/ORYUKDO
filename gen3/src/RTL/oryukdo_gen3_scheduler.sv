`timescale 1ns/1ps
// Compile only gen3/files.f (do not mix generation source directories).
// Registration tool overrides these module names in its generated file list.
`ifndef ORYUKDO_GEN3_PREDICTOR
`define ORYUKDO_GEN3_PREDICTOR oryukdo_gen3_predictor
`endif
`ifndef ORYUKDO_GEN3_LSQ
`define ORYUKDO_GEN3_LSQ oryukdo_gen3_lsq
`endif
module oryukdo_gen3_scheduler #(
    parameter int PC_W=32, DATA_W=32, IMM_W=32, UOP_W=5,
    parameter int ARCH=32, PHY=64, WINDOWS=8, WINDOW_SIZE=16,
    parameter int DECODE=2, DISPATCH=DECODE, RETURNS=DECODE,
    parameter int AGU_LANES=1, MEM_RESULTS=1, EX_RESULTS=EX_LANES,
    parameter int MEM_OUTSTANDING=4,
    parameter bit MEM_TAGGED_RESPONSES=0,
    parameter int PATHS=3, EX_LANES=5, GEN_W=32, EPOCH_W=32, PC_STEP=4,
    parameter int ENTRIES=128, ISSUE=EX_LANES, UPDATES=EX_LANES+1, RS_DEPTH=32, LSQ_DEPTH=32,
    parameter int PATH_LANES[PATHS]='{1,3,1},
    localparam int SLOTS=WINDOWS*WINDOW_SIZE,
    localparam int SW=(SLOTS>1)?$clog2(SLOTS):1, TW=SW+GEN_W,
    localparam int FW=(WINDOWS>1)?$clog2(WINDOWS):1,
    localparam int AW=$clog2(ARCH), PW=$clog2(PHY), XW=$clog2(PATHS),
    localparam int EX_W=PC_W+TW+FW+XW+UOP_W+IMM_W+3*PW,
    localparam int MEM_ID_W=(MEM_OUTSTANDING>1)?$clog2(MEM_OUTSTANDING):1,
    localparam int RESULTS=EX_RESULTS+MEM_RESULTS
)(
    input wire  clk,
    input wire  reset_n,
    input wire [PC_W-1:0] i_reset_pc,
    output wire [PC_W-1:0] o_fetch_pc,
    output wire [EPOCH_W-1:0] o_fetch_epoch,
    input wire [DECODE-1:0] i_decode_valid,
    output wire [DECODE-1:0] o_decode_ready,
    input wire [EPOCH_W-1:0] i_decode_epoch,
    input wire [DECODE*(PC_W)-1:0] i_decode_pc,
    input wire [DECODE*(XW)-1:0] i_decode_path,
    input wire [DECODE*(UOP_W)-1:0] i_decode_uop,
    input wire [DECODE*(IMM_W)-1:0] i_decode_imm,
    input wire [DECODE*(AW)-1:0] i_decode_rd,
    input wire [DECODE*(AW)-1:0] i_decode_rs1,
    input wire [DECODE*(AW)-1:0] i_decode_rs2,
    input wire [DECODE-1:0] i_decode_write,
    input wire [DECODE-1:0] i_decode_control,
    input wire [DECODE-1:0] i_decode_memory,
    input wire [DECODE-1:0] i_decode_store,
    input wire [DECODE-1:0] i_decode_csr,
    input wire [DECODE-1:0] i_decode_end,
    input wire [DECODE-1:0] i_decode_fault,
    input wire [DECODE*5-1:0] i_decode_cause,
    input wire [DECODE*(PC_W)-1:0] i_decode_tval,
    output wire [EX_LANES-1:0] o_ex_valid,
    input wire [EX_LANES-1:0] i_ex_ready,
    output wire [EX_LANES*EX_W-1:0] o_ex_data,
    output wire [EX_LANES*TW-1:0] o_ex_token,
    output wire [EX_LANES-1:0] o_ex_memory,
    output wire [EX_LANES-1:0] o_ex_store,
    output wire [EX_LANES-1:0] o_ex_csr,
    input wire [EX_RESULTS-1:0] i_result_valid,
    input wire [EX_RESULTS-1:0] i_result_fault,
    input wire [EX_RESULTS*TW-1:0] i_result_token,
    input wire [EX_RESULTS*DATA_W-1:0] i_result_data,
    input wire [EX_RESULTS*PC_W-1:0] i_result_next,
    input wire [EX_RESULTS*PC_W-1:0] i_result_tval,
    input wire [EX_RESULTS*5-1:0] i_result_cause,
    output wire [EX_RESULTS-1:0] o_result_ready,
    input wire [EX_LANES-1:0] i_cancel_valid,
    input wire [EX_LANES*TW-1:0] i_cancel_token,
    output wire [RESULTS-1:0] o_wb_valid,
    output wire [RESULTS*PW-1:0] o_wb_phy,
    output wire [RESULTS*DATA_W-1:0] o_wb_data,
    output wire [RESULTS*UOP_W-1:0] o_wb_uop,
    output wire [SLOTS-1:0] o_kill,
    input wire [AGU_LANES-1:0] i_agu_valid,
    input wire [AGU_LANES*(TW)-1:0] i_agu_token,
    input wire  i_interrupt,
    input wire [4:0] i_interrupt_cause,
    input wire [PC_W-1:0] i_trap_vector,
    output wire  o_redirect,
    output wire  o_trap,
    output wire  o_trap_interrupt,
    output wire [PC_W-1:0] o_redirect_pc,
    output wire [PC_W-1:0] o_trap_pc,
    output wire [PC_W-1:0] o_trap_tval,
    output wire [4:0] o_trap_cause,
    output wire  o_window_confirm,
    output wire [FW-1:0] o_confirm_window,
    output wire  o_recovering,
    output wire [AGU_LANES-1:0] o_agu_ready,
    input wire [AGU_LANES*(PC_W)-1:0] i_agu_address, i_agu_tval,
    input wire [AGU_LANES*(DATA_W)-1:0] i_agu_data,
    input wire [AGU_LANES*(DATA_W/8)-1:0] i_agu_mask,
    input wire [AGU_LANES-1:0] i_agu_nonspec, i_agu_fault,
    input wire [AGU_LANES*5-1:0] i_agu_cause,
    output wire o_mem_valid, o_mem_store,
    input wire i_mem_ready,
    output wire [PC_W-1:0] o_mem_address,
    output wire [DATA_W-1:0] o_mem_data,
    output wire [DATA_W/8-1:0] o_mem_mask,
    output wire [MEM_ID_W-1:0] o_mem_id,
    input wire [MEM_ID_W-1:0] i_mem_response_id,
    input wire i_mem_response_valid,
    output wire o_mem_response_ready,
    input wire [DATA_W-1:0] i_mem_response_data,
    input wire i_mem_response_fault,
    input wire [4:0] i_mem_response_cause,
    output wire o_system_error_valid,
    input wire i_system_error_ready,
    output wire [PC_W-1:0] o_system_error_address,
    output wire [4:0] o_system_error_cause
);
    wire [PC_W-1:0] i_prediction_next;
    wire [EX_LANES-1:0] o_rs_get;
    wire  i_serial_valid;
    wire [AGU_LANES-1:0] i_agu_ready;
    wire [SLOTS-1:0] o_confirm;
    wire [DISPATCH-1:0] o_dispatch_valid;
    wire  o_predict_valid;
    wire [EPOCH_W-1:0] i_prediction_epoch;
    wire [DECODE-1:0] i_mem_allocate_ready;
    wire  i_predict_ready;
    wire [EX_LANES-1:0] i_rs_valid;
    wire [TW-1:0] i_serial_token;
    wire [AGU_LANES-1:0] o_agu_live;
    wire [AGU_LANES-1:0] o_agu_drop;
    wire [PC_W-1:0] o_predict_pc;
    wire [PHY-1:0] o_phy_ready;
    wire [PC_W-1:0] i_prediction_pc;
    wire  i_prediction_valid;
    wire [DECODE-1:0] o_mem_reserve, o_mem_allocate;
    wire [DISPATCH*(EX_W+2)-1:0] o_dispatch_data;
    wire [EX_LANES*EX_W-1:0] i_rs_data;
    wire [PC_W-1:0] o_predict_update_next;
    wire  o_backend_reset_n;
    wire [DECODE*TW-1:0] o_mem_token;
    wire [DISPATCH-1:0] i_dispatch_ready;
    wire  i_mem_confirmed_empty;
    wire [DECODE-1:0] allocate_store;
    wire [SLOTS-1:0] o_safe;
    wire [EPOCH_W-1:0] o_predict_epoch;
    wire  o_predict_update_valid;
    wire  o_prediction_ready;
    wire  i_mem_kill_drained;
    wire [PC_W-1:0] o_predict_update_pc;
    wire [MEM_RESULTS-1:0] memory_done_valid, memory_done_fault;
    wire [MEM_RESULTS*TW-1:0] memory_done_token;
    wire [MEM_RESULTS*DATA_W-1:0] memory_done_data;
    wire [MEM_RESULTS*5-1:0] memory_done_cause;
    wire [MEM_RESULTS*PC_W-1:0] memory_done_tval;
    wire [AGU_LANES-1:0] memory_agu_ready;
    wire [RESULTS-1:0] result_ready;
    assign o_result_ready=result_ready[EX_RESULTS-1:0];
    assign o_agu_ready=o_agu_drop | (o_agu_live & memory_agu_ready);
    assign i_agu_ready=o_agu_ready;
    oryukdo_gen3_fcl #(.PC_W(PC_W),.DATA_W(DATA_W),.IMM_W(IMM_W),.UOP_W(UOP_W),
        .ARCH(ARCH),.PHY(PHY),.WINDOWS(WINDOWS),.WINDOW_SIZE(WINDOW_SIZE),.PATHS(PATHS),
        .EX_LANES(EX_LANES),.EX_RESULTS(EX_RESULTS),.DECODE(DECODE),.DISPATCH(DISPATCH),.RETURNS(RETURNS),
        .AGU_LANES(AGU_LANES),.MEM_RESULTS(MEM_RESULTS),.GEN_W(GEN_W),.EPOCH_W(EPOCH_W),.PC_STEP(PC_STEP)) U_FCL (
        .clk(clk),
        .reset_n(reset_n),
        .i_reset_pc(i_reset_pc),
        .o_fetch_pc(o_fetch_pc),
        .o_fetch_epoch(o_fetch_epoch),
        .i_decode_valid(i_decode_valid),
        .o_decode_ready(o_decode_ready),
        .i_decode_epoch(i_decode_epoch),
        .i_decode_pc(i_decode_pc),
        .i_decode_path(i_decode_path),
        .i_decode_uop(i_decode_uop),
        .i_decode_imm(i_decode_imm),
        .i_decode_rd(i_decode_rd),
        .i_decode_rs1(i_decode_rs1),
        .i_decode_rs2(i_decode_rs2),
        .i_decode_write(i_decode_write),
        .i_decode_control(i_decode_control),
        .i_decode_memory(i_decode_memory),
        .i_decode_store(i_decode_store),
        .i_decode_csr(i_decode_csr),
        .i_decode_end(i_decode_end),
        .i_decode_fault(i_decode_fault),
        .i_decode_cause(i_decode_cause),
        .i_decode_tval(i_decode_tval),
        .o_predict_valid(o_predict_valid),
        .i_predict_ready(i_predict_ready),
        .o_predict_pc(o_predict_pc),
        .o_predict_epoch(o_predict_epoch),
        .i_prediction_valid(i_prediction_valid),
        .o_prediction_ready(o_prediction_ready),
        .i_prediction_pc(i_prediction_pc),
        .i_prediction_next(i_prediction_next),
        .i_prediction_epoch(i_prediction_epoch),
        .o_predict_update_valid(o_predict_update_valid),
        .o_predict_update_pc(o_predict_update_pc),
        .o_predict_update_next(o_predict_update_next),
        .o_backend_reset_n(o_backend_reset_n),
        .o_dispatch_valid(o_dispatch_valid),
        .i_dispatch_ready(i_dispatch_ready),
        .o_dispatch_data(o_dispatch_data),
        .o_phy_ready(o_phy_ready),
        .i_rs_valid(i_rs_valid),
        .o_rs_get(o_rs_get),
        .i_rs_data(i_rs_data),
        .o_ex_valid(o_ex_valid),
        .i_ex_ready(i_ex_ready),
        .o_ex_data(o_ex_data),
        .o_ex_token(o_ex_token),
        .o_ex_memory(o_ex_memory),
        .o_ex_store(o_ex_store),
        .o_ex_csr(o_ex_csr),
        .i_result_valid({memory_done_valid,i_result_valid}),
        .i_result_fault({memory_done_fault,i_result_fault}),
        .i_result_token({memory_done_token,i_result_token}),
        .i_result_data({memory_done_data,i_result_data}),
        .i_result_next({{(MEM_RESULTS*PC_W){1'b0}},i_result_next}),
        .i_result_tval({memory_done_tval,i_result_tval}),
        .i_result_cause({memory_done_cause,i_result_cause}),
        .o_result_ready(result_ready),
        .i_cancel_valid(i_cancel_valid),
        .i_cancel_token(i_cancel_token),
        .o_wb_valid(o_wb_valid),
        .o_wb_phy(o_wb_phy),
        .o_wb_data(o_wb_data),
        .o_wb_uop(o_wb_uop),
        .o_mem_reserve(o_mem_reserve),.o_mem_allocate(o_mem_allocate),
        .o_mem_store(allocate_store),
        .o_mem_token(o_mem_token),
        .i_mem_allocate_ready(i_mem_allocate_ready),
        .o_kill(o_kill),
        .o_confirm(o_confirm),
        .o_safe(o_safe),
        .i_mem_kill_drained(i_mem_kill_drained),
        .i_mem_confirmed_empty(i_mem_confirmed_empty),
        .i_serial_valid(i_serial_valid),
        .i_serial_token(i_serial_token),
        .i_agu_valid(i_agu_valid),
        .i_agu_token(i_agu_token),
        .i_agu_ready(i_agu_ready),
        .o_agu_live(o_agu_live),
        .o_agu_drop(o_agu_drop),
        .i_interrupt(i_interrupt),
        .i_interrupt_cause(i_interrupt_cause),
        .i_trap_vector(i_trap_vector),
        .o_redirect(o_redirect),
        .o_trap(o_trap),
        .o_trap_interrupt(o_trap_interrupt),
        .o_redirect_pc(o_redirect_pc),
        .o_trap_pc(o_trap_pc),
        .o_trap_tval(o_trap_tval),
        .o_trap_cause(o_trap_cause),
        .o_window_confirm(o_window_confirm),
        .o_confirm_window(o_confirm_window),
        .o_recovering(o_recovering)
    );
    `ORYUKDO_GEN3_PREDICTOR #(.PC_W(PC_W),.EPOCH_W(EPOCH_W),.PC_STEP(PC_STEP)) U_PREDICTOR (
        .clk(clk),.reset_n(reset_n),.i_flush(o_redirect || o_recovering),
        .i_request_valid(o_predict_valid),.o_request_ready(i_predict_ready),
        .i_request_pc(o_predict_pc),.i_request_epoch(o_predict_epoch),
        .o_response_valid(i_prediction_valid),.i_response_ready(o_prediction_ready),
        .o_response_pc(i_prediction_pc),.o_response_next(i_prediction_next),.o_response_epoch(i_prediction_epoch),
        .i_update_valid(o_predict_update_valid),.i_update_pc(o_predict_update_pc),.i_update_next(o_predict_update_next));
    `ORYUKDO_GEN3_LSQ #(.DEPTH(LSQ_DEPTH),.SLOTS(SLOTS),.TOKEN_W(TW),.ADDR_W(PC_W),.DATA_W(DATA_W),
        .ALLOC_LANES(DECODE),.AGU_LANES(AGU_LANES),.COMPLETE_LANES(MEM_RESULTS),
        .OUTSTANDING(MEM_OUTSTANDING),.TAGGED_RESPONSES(MEM_TAGGED_RESPONSES)) U_LSQ (
        .clk(clk),.reset_n(reset_n),.i_reserve(o_mem_reserve),.i_allocate(o_mem_allocate),.i_store(allocate_store),.i_token(o_mem_token),
        .o_allocate_ready(i_mem_allocate_ready),.i_kill(o_kill),.i_confirm(o_confirm),.i_safe(o_safe),
        .o_kill_drained(i_mem_kill_drained),.o_confirmed_empty(i_mem_confirmed_empty),
        .i_agu_valid(i_agu_valid & o_agu_live),.o_agu_ready(memory_agu_ready),.i_agu_token(i_agu_token),
        .i_agu_address(i_agu_address),.i_agu_tval(i_agu_tval),.i_agu_data(i_agu_data),.i_agu_mask(i_agu_mask),
        .i_agu_nonspec(i_agu_nonspec),.i_agu_fault(i_agu_fault),.i_agu_cause(i_agu_cause),
        .o_serial_valid(i_serial_valid),.o_serial_token(i_serial_token),
        .o_complete_valid(memory_done_valid),.i_complete_ready(result_ready[EX_RESULTS+:MEM_RESULTS]),
        .o_complete_token(memory_done_token),.o_complete_data(memory_done_data),
        .o_complete_tval(memory_done_tval),.o_complete_fault(memory_done_fault),.o_complete_cause(memory_done_cause),
        .o_request_id(o_mem_id),.i_response_id(i_mem_response_id),
        .o_request_valid(o_mem_valid),.i_request_ready(i_mem_ready),.o_request_store(o_mem_store),
        .o_request_address(o_mem_address),.o_request_data(o_mem_data),.o_request_mask(o_mem_mask),
        .i_response_valid(i_mem_response_valid),.o_response_ready(o_mem_response_ready),
        .i_response_data(i_mem_response_data),.i_response_fault(i_mem_response_fault),.i_response_cause(i_mem_response_cause),
        .o_error_valid(o_system_error_valid),.i_error_ready(i_system_error_ready),
        .o_error_address(o_system_error_address),.o_error_cause(o_system_error_cause));
    localparam int CHANNELS=DISPATCH+ISSUE, READY_W=$clog2(ENTRIES)+PW;
    wire [DISPATCH-1:0] ist_get, prm_space;
    wire [CHANNELS-1:0] ist_valid, rs_get;
    wire [CHANNELS*EX_W-1:0] ist_data;
    wire [DISPATCH*2-1:0] wait_valid;
    wire [DISPATCH*2*READY_W-1:0] wait_data;
    wire [UPDATES-1:0] notify_valid;
    wire [UPDATES*READY_W-1:0] notify_data;
    assign i_dispatch_ready=ist_get & prm_space & {DISPATCH{o_backend_reset_n}};
    oryukdo_gen3_instruction_state_table #( .IS_INST_PC_BITWIDTH(PC_W+TW), .IS_INST_IMM(IMM_W), .IS_INST_REGS(ARCH),
 .EX_INST_MICROOP_BITWIDTH(UOP_W), .STRUCT_DECODE_NEW_INST(DISPATCH),
 .STRUCT_INST_STATE_ENTRIES(ENTRIES), .STRUCT_PHYREGS(PHY),
 .STRUCT_EX_PATH(PATHS), .STRUCT_RS_OUT_ENTRY(PATH_LANES), .STRUCT_EX_CORES(EX_LANES),
 .STRUCT_EX_OUT_RESULT('{default:1}), .STRUCT_EX_OUT_RESULT_SUM(RESULTS), .STRUCT_PRM_ENTRY_UPDATE(UPDATES),
 .STRUCT_PRM_ENTRY_BUFFER(4), .STRUCT_UNALLOCATE_PHYREG(1),
 .STRUCT_FLOW_WINDOWS(WINDOWS), .STRUCT_FLOW_PC_MAX_RANGE(WINDOW_SIZE), .STRUCT_IST_ISSUE_WIDTH(ISSUE)) U_IST (
        .clk(clk),.reset_n(o_backend_reset_n),
        .i_nel_new_inst_valid(o_dispatch_valid & i_dispatch_ready),
        .o_nel_new_inst_get(ist_get),.i_nel_new_inst_data(o_dispatch_data),
        .i_prm_ready_phyreg_valid(notify_valid),.i_prm_ready_phyreg_data(notify_data),
        .o_rs_ready_inst_valid(ist_valid),.i_rs_ready_inst_get(rs_get),.o_rs_ready_inst_data(ist_data),
        .o_prm_wait_phyreg_valid(wait_valid),.o_prm_wait_phyreg_data(wait_data));
    oryukdo_gen3_ready_station #( .IS_INST_PC_BITWIDTH(PC_W+TW), .IS_INST_IMM(IMM_W), .IS_INST_REGS(ARCH),
 .EX_INST_MICROOP_BITWIDTH(UOP_W), .STRUCT_DECODE_NEW_INST(DISPATCH),
 .STRUCT_INST_STATE_ENTRIES(ENTRIES), .STRUCT_PHYREGS(PHY),
 .STRUCT_EX_PATH(PATHS), .STRUCT_RS_OUT_ENTRY(PATH_LANES), .STRUCT_EX_CORES(EX_LANES),
 .STRUCT_EX_OUT_RESULT('{default:1}), .STRUCT_EX_OUT_RESULT_SUM(RESULTS), .STRUCT_PRM_ENTRY_UPDATE(UPDATES),
 .STRUCT_PRM_ENTRY_BUFFER(4), .STRUCT_UNALLOCATE_PHYREG(1),
 .STRUCT_FLOW_WINDOWS(WINDOWS), .STRUCT_FLOW_PC_MAX_RANGE(WINDOW_SIZE),.STRUCT_IST_ISSUE_WIDTH(ISSUE),.STRUCT_RS_FIFO_WIDTH(RS_DEPTH)) U_RS (
        .clk(clk),.reset_n(o_backend_reset_n),.i_ist_ready_inst_valid(ist_valid),
        .o_ist_ready_inst_get(rs_get),.i_ist_ready_inst_data(ist_data),
        .o_ex_wait_inst_valid(i_rs_valid),.i_ex_wait_inst_get(o_rs_get),.o_ex_wait_inst_data(i_rs_data));
    oryukdo_gen3_dependency_mapper #( .IS_INST_PC_BITWIDTH(PC_W+TW), .IS_INST_IMM(IMM_W), .IS_INST_REGS(ARCH),
 .EX_INST_MICROOP_BITWIDTH(UOP_W), .STRUCT_DECODE_NEW_INST(DISPATCH),
 .STRUCT_INST_STATE_ENTRIES(ENTRIES), .STRUCT_PHYREGS(PHY),
 .STRUCT_EX_PATH(PATHS), .STRUCT_RS_OUT_ENTRY(PATH_LANES), .STRUCT_EX_CORES(EX_LANES),
 .STRUCT_EX_OUT_RESULT('{default:1}), .STRUCT_EX_OUT_RESULT_SUM(RESULTS), .STRUCT_PRM_ENTRY_UPDATE(UPDATES),
 .STRUCT_PRM_ENTRY_BUFFER(4), .STRUCT_UNALLOCATE_PHYREG(1),
 .STRUCT_FLOW_WINDOWS(WINDOWS), .STRUCT_FLOW_PC_MAX_RANGE(WINDOW_SIZE)) U_PRM (
        .clk(clk),.reset_n(o_backend_reset_n),
        .i_ready_state(o_phy_ready),.i_external_allocate_valid({DISPATCH{1'b1}}),.i_external_allocate_data('0),
        .i_ist_wait_phyreg_valid(wait_valid),.i_ist_wait_phyreg_data(wait_data),
        .i_wbc_done_phyreg_valid(o_wb_valid),.i_wbc_done_phyreg_data(o_wb_phy),
        .i_fcl_unallocate_phyreg_valid('0),.i_fcl_unallocate_phyreg_data('0),
        .o_nel_phyreg_valid(prm_space),.i_nel_phyreg_get('0),.o_nel_phyreg_data(),
        .o_ist_ready_phyreg_valid(notify_valid),.o_ist_ready_phyreg_data(notify_data));
    initial begin
        integer lanes;
        lanes=0;
        for(int p=0;p<PATHS;p++) begin
            if(PATH_LANES[p]<1) $fatal(1,"Each path needs a lane");
            lanes+=PATH_LANES[p];
        end
        if(lanes!=EX_LANES || ENTRIES<DISPATCH || ENTRIES<2 || LSQ_DEPTH<2) $fatal(1,"Invalid backend dimensions");
    end
endmodule
