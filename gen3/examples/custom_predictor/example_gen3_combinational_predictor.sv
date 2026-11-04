`timescale 1ns/1ps
// Same PC/epoch request-response identity as ORYUKDO Gen2, now backpressured.
// Response is held until consumed; flush must drop any held prediction.
module example_gen3_combinational_predictor #(
    parameter int PC_W=32, EPOCH_W=32, PC_STEP=4
)(
    input wire clk, reset_n, i_flush,
    input wire i_request_valid,
    output wire o_request_ready,
    input wire [PC_W-1:0] i_request_pc,
    input wire [EPOCH_W-1:0] i_request_epoch,
    output wire o_response_valid,
    input wire i_response_ready,
    output wire [PC_W-1:0] o_response_pc, o_response_next,
    output wire [EPOCH_W-1:0] o_response_epoch,
    input wire i_update_valid,
    input wire [PC_W-1:0] i_update_pc, i_update_next
);
    // Zero-latency implementation exercises same-cycle request/response.
    assign o_request_ready=reset_n && !i_flush && i_response_ready;
    assign o_response_valid=reset_n && !i_flush && i_request_valid;
    assign o_response_pc=i_request_pc;
    assign o_response_epoch=i_request_epoch;
    assign o_response_next=i_request_pc+PC_W'(PC_STEP);
endmodule
