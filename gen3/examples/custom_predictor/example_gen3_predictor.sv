`timescale 1ns/1ps
// Same PC/epoch request-response identity as ORYUKDO Gen2, now backpressured.
// Response is held until consumed; flush must drop any held prediction.
module example_gen3_predictor #(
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
    // Small last-target BTB. No speculative history, so only the response
    // register is flushed; training tables survive recovery.
    localparam int BTB_ENTRIES=16;
    logic [BTB_ENTRIES-1:0] valid;
    logic [PC_W-1:0] tags[BTB_ENTRIES], targets[BTB_ENTRIES];
    wire [3:0] request_index=4'((i_request_pc/PC_STEP)%BTB_ENTRIES);
    wire [3:0] update_index=4'((i_update_pc/PC_STEP)%BTB_ENTRIES);
    always_ff @(posedge clk or negedge reset_n) begin
        if(!reset_n) begin
            valid<='0;
            for(int n=0;n<BTB_ENTRIES;n++) begin tags[n]<='0; targets[n]<='0; end
        end else if(i_update_valid) begin
            valid[update_index]<=1; tags[update_index]<=i_update_pc; targets[update_index]<=i_update_next;
        end
    end
    assign o_request_ready=reset_n && !i_flush && !o_response_valid;
    always_ff @(posedge clk or negedge reset_n) begin
        if(!reset_n) begin
            o_response_valid<=0; o_response_pc<='0; o_response_next<='0; o_response_epoch<='0;
        end else if(i_flush) o_response_valid<=0;
        else begin
            if(o_response_valid && i_response_ready) o_response_valid<=0;
            if(i_request_valid && o_request_ready) begin
                o_response_valid<=1; o_response_pc<=i_request_pc;
                o_response_next<=(valid[request_index] && tags[request_index]==i_request_pc) ? targets[request_index] : i_request_pc+PC_W'(PC_STEP); o_response_epoch<=i_request_epoch;
            end
        end
    end
endmodule
