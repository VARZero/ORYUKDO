`timescale 1ns/1ps
// Direct FCL test: asymmetric lane backpressure and recovery of work which
// reached the backend but never started EX. No internal force/override.
module tb_gen3_dispatch;
    localparam int SLOTS=16, SW=4, TW=12, PW=5, FW=2;
    localparam int EX_W=32+TW+FW+1+5+32+3*PW;
    logic clk=0, reset_n=0;
    always #5 clk=~clk;
    logic [2:0] decode_valid=0, decode_ready, decode_control=0;
    logic [95:0] decode_pc=0;
    wire [31:0] fetch_pc, predict_pc;
    wire [7:0] epoch, predict_epoch;
    wire predict_valid;
    logic [2:0] dispatch_ready=0;
    wire [2:0] dispatch_valid;
    wire [3*(EX_W+2)-1:0] dispatch_data;
    logic rs_valid=0;
    logic [EX_W-1:0] rs_data=0, branch_packet;
    wire ex_valid, rs_get;
    wire [TW-1:0] ex_token;
    logic result_valid=0;
    logic [TW-1:0] result_token=0;
    wire recovering, redirect;
    wire [31:0] redirect_pc;
    oryukdo_gen3_fcl #(.ARCH(16),.PHY(32),.WINDOWS(4),.WINDOW_SIZE(4),
        .DECODE(3),.DISPATCH(3),.RETURNS(3),.PATHS(2),.EX_LANES(1),
        .EX_RESULTS(1),.MEM_RESULTS(1),.GEN_W(8),.EPOCH_W(8)) dut (
        .clk(clk),.reset_n(reset_n),.i_reset_pc(32'b0),.o_fetch_pc(fetch_pc),.o_fetch_epoch(epoch),
        .i_decode_valid(decode_valid),.o_decode_ready(decode_ready),.i_decode_epoch(epoch),.i_decode_pc(decode_pc),
        .i_decode_path('0),.i_decode_uop('0),.i_decode_imm('0),.i_decode_rd('0),.i_decode_rs1('0),.i_decode_rs2('0),
        .i_decode_write('0),.i_decode_control(decode_control),.i_decode_memory('0),.i_decode_store('0),
        .i_decode_csr('0),.i_decode_end('0),.i_decode_fault('0),.i_decode_cause('0),.i_decode_tval('0),
        .o_predict_valid(predict_valid),.i_predict_ready(1'b1),.o_predict_pc(predict_pc),.o_predict_epoch(predict_epoch),
        .i_prediction_valid(predict_valid),.i_prediction_pc(predict_pc),.i_prediction_next(predict_pc+32'd4),
        .i_prediction_epoch(predict_epoch),.o_dispatch_valid(dispatch_valid),.i_dispatch_ready(dispatch_ready),.o_dispatch_data(dispatch_data),
        .i_rs_valid(rs_valid),.i_rs_data(rs_data),.o_rs_get(rs_get),.o_ex_valid(ex_valid),.i_ex_ready(1'b1),.o_ex_token(ex_token),
        .i_result_valid({1'b0,result_valid}),.i_result_fault('0),.i_result_token({TW'(0),result_token}),
        .i_result_data('0),.i_result_next({32'b0,32'd128}),.i_result_tval('0),.i_result_cause('0),
        .i_cancel_valid('0),.i_cancel_token('0),.i_mem_allocate_ready('1),.i_mem_kill_drained(1'b1),.i_mem_confirmed_empty(1'b1),
        .i_serial_valid(1'b0),.i_serial_token('0),.i_agu_valid('0),.i_agu_token('0),.i_agu_ready('0),
        .i_interrupt(1'b0),.i_interrupt_cause('0),.i_trap_vector('0),.o_recovering(recovering),.o_redirect(redirect),.o_redirect_pc(redirect_pc));
    integer undo_visits=0;
    always @(posedge clk) if(reset_n && dut.state==4 && dut.undo_cursor>=0) begin
        assert(dut.ins[dut.undo_slot].valid) else $fatal(1,"visited unused Undo slot");
        undo_visits++;
    end
    task automatic step; @(posedge clk); #1; @(negedge clk); endtask
    task automatic feed(input int pc, count, input bit branch=0);
        decode_valid=3'((1<<count)-1); decode_control=branch ? 3'b001 : 0;
        for(int l=0;l<3;l++) decode_pc[l*32+:32]=32'(pc+l*4);
        do begin @(posedge clk); end while((decode_ready & decode_valid)!=decode_valid);
        #1; @(negedge clk); decode_valid=0; decode_control=0;
    endtask
    task automatic take(input logic [2:0] ready_mask, valid_mask, input int first_pc, count);
        dispatch_ready=ready_mask; #1;
        assert(dispatch_valid==valid_mask) else $fatal(1,"valid prefix %b expected %b",dispatch_valid,valid_mask);
        for(int l=0;l<count;l++) assert(dispatch_data[l*(EX_W+2)+:32]==32'(first_pc+4*l))
            else $fatal(1,"FIFO order at lane %0d",l);
        assert($countones(dispatch_valid & dispatch_ready)==count);
        step(); dispatch_ready=0;
    endtask
    initial begin
        step(); reset_n=1; step();
        feed(0,3);
        // Lane 2 ready cannot bypass blocked lane 1; lane 0 may still advance.
        take(3'b101,3'b011,0,1);
        take(3'b110,3'b001,4,0);
        take(3'b011,3'b011,4,2);
        assert(dut.dispatch_pending==0);
        // None of the three accepted ALUs started EX. Only the branch starts.
        feed(12,1,1);
        #1; branch_packet=dispatch_data[0+:EX_W];
        take(3'b111,3'b001,12,1);
        // Fill the remaining windows while dispatch is stalled. These IDs
        // must be discarded on the branch event, along with backend entries.
        feed(16,3); feed(28,3); feed(40,2);
        assert(dut.dispatch_pending==8);
        rs_data=branch_packet; rs_valid=1; #1;
        assert(ex_valid && rs_get); result_token=ex_token;
        step(); rs_valid=0; result_valid=1; step(); result_valid=0;
        assert(recovering && redirect && redirect_pc==128);
        assert(dut.dispatch_pending==0);
        while(recovering) step();
        assert(undo_visits==12 && undo_visits<SLOTS) else $fatal(1,"sparse Undo coverage %0d",undo_visits);
        assert(dut.dispatch_pending==3) else $fatal(1,"unstarted survivors not rebuilt");
        // Prepending during reverse UNDO must restore original program order.
        take(3'b101,3'b011,0,1);
        take(3'b111,3'b011,4,2);
        assert(dut.dispatch_pending==0);
        // New allocations append behind the replay queue's wrapped pointers.
        feed(128,3); take(3'b111,3'b111,128,3);
        feed(140,3); take(3'b111,3'b111,140,3);
        assert(dut.dispatch_pending==0);
        $display("PASS gen3 dispatch prefix backpressure, kill, reverse-undo replay, wrapped append, 12 allocated Undo visits instead of 16");
        $finish;
    end
    initial begin #10000; $fatal(1,"dispatch test timeout"); end
endmodule
