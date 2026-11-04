`timescale 1ns/1ps
module tb_gen3_predictor;
    localparam int PC_W=32,EPOCH_W=8,PC_STEP=4;
    logic clk=0,reset_n=0,i_flush=0,i_request_valid=0,o_request_ready;
    logic [31:0] i_request_pc=0,o_response_pc,o_response_next,i_update_pc=0,i_update_next=0;
    logic [7:0] i_request_epoch=0,o_response_epoch;
    logic o_response_valid,i_response_ready=0,i_update_valid=0;
    `ORYUKDO_GEN3_PREDICTOR #(.PC_W(PC_W),.EPOCH_W(EPOCH_W),.PC_STEP(PC_STEP)) dut (.*);
    logic request_sent=0;
    always @(posedge clk) if(i_request_valid && o_request_ready) request_sent=1;
    always #5 clk=~clk;
    task automatic tick(input int n=1); repeat(n) @(negedge clk); endtask
    task automatic request(input int pc,epoch);
        request_sent=0; i_request_valid=1; i_request_pc=pc; i_request_epoch=EPOCH_W'(epoch);
        tick(); if(request_sent) i_request_valid=0;
        while(!o_response_valid) begin tick(); if(request_sent) i_request_valid=0; end
        assert(o_response_pc==PC_W'(pc) && o_response_epoch==EPOCH_W'(epoch));
    endtask
    initial begin
        logic [31:0] saved_next;
        tick(2); reset_n=1; tick();
        request(16,3); saved_next=o_response_next;
        tick(4); assert(o_response_valid && o_response_pc==16 && o_response_epoch==3 && o_response_next==saved_next);
        i_flush=1; tick(); i_request_valid=0; i_flush=0; assert(!o_response_valid);
        i_update_valid=1; i_update_pc=16; i_update_next=128; tick(); i_update_valid=0;
        request(16,4); saved_next=o_response_next;
        assert(saved_next==20 || saved_next==128);
        i_response_ready=1; tick(); i_request_valid=0; i_response_ready=0;
        request(24,5); assert(o_response_pc==24 && o_response_epoch==5);
        i_response_ready=1; tick(); i_request_valid=0; #1; assert(!o_response_valid);
        $display("PASS gen3 predictor flush, epochs and backpressure"); $finish;
    end
    initial begin #10000; $fatal(1,"predictor timeout"); end
endmodule
