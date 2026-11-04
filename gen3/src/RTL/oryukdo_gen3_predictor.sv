`timescale 1ns/1ps
// Same PC/epoch request-response identity as ORYUKDO Gen2, now backpressured.
// Response is held until consumed; flush must drop any held prediction.
module oryukdo_gen3_predictor #(
    parameter int PC_W=32, EPOCH_W=32, PC_STEP=4
)(
    input wire clk, reset_n, i_flush,
    input wire i_request_valid,
    output wire o_request_ready,
    input wire [PC_W-1:0] i_request_pc,
    input wire [EPOCH_W-1:0] i_request_epoch,
    output logic o_response_valid,
    input wire i_response_ready,
    output logic [PC_W-1:0] o_response_pc, o_response_next,
    output logic [EPOCH_W-1:0] o_response_epoch,
    input wire i_update_valid,
    input wire [PC_W-1:0] i_update_pc, i_update_next
);
    // Baseline: predict fall-through. Custom modules may add BTB/BHT/RAS.
    assign o_request_ready=reset_n && !i_flush && !o_response_valid;
    always_ff @(posedge clk or negedge reset_n) begin
        if(!reset_n) begin
            o_response_valid<=0; o_response_pc<='0; o_response_next<='0; o_response_epoch<='0;
        end else if(i_flush) o_response_valid<=0;
        else begin
            if(o_response_valid && i_response_ready) o_response_valid<=0;
            if(i_request_valid && o_request_ready) begin
                o_response_valid<=1; o_response_pc<=i_request_pc;
                o_response_next<=i_request_pc+PC_W'(PC_STEP); o_response_epoch<=i_request_epoch;
            end
        end
    end
endmodule
