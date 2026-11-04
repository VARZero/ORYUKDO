`timescale 1ns/1ps
// Prefix allocation with intra-bundle RAW/WAW forwarding. Each writer gets
// its own PHY and undo record, including overwritten writers in one bundle.
module oryukdo_gen3_rename #(
    parameter int ARCH=32, PHY=64, RESULTS=4, LANES=1, RETURNS=1,
    localparam int AW=$clog2(ARCH), PW=$clog2(PHY)
)(
    input wire clk, reset_n,
    input wire [LANES*AW-1:0] i_rd, i_rs1, i_rs2,
    input wire [LANES-1:0] i_valid, i_write, i_allocate,
    output logic [LANES-1:0] o_available,
    output logic [LANES*PW-1:0] o_new, o_old, o_rs1, o_rs2,
    output wire [PHY-1:0] o_ready,
    input wire [RESULTS-1:0] i_done,
    input wire [RESULTS*PW-1:0] i_done_phy,
    input wire i_undo,
    input wire [AW-1:0] i_undo_arch,
    input wire [PW-1:0] i_undo_old, i_undo_new,
    input wire [RETURNS-1:0] i_free_old,
    input wire [RETURNS*PW-1:0] i_old_phy
);
    logic [PW-1:0] map[ARCH];
    logic [PHY-1:0] free_phy, ready_phy;
    localparam int PHY_LEAVES=1<<$clog2(PHY), LANE_LEAVES=1<<$clog2(LANES),
        CW=$clog2(LANES+1);
    // Each node keeps up to LANES lowest free IDs, in ascending order.
    // All lanes consume this shared list; no lane removes an ID on the next
    // lane's allocation path. Counts saturate at the requested maximum width.
    logic [CW-1:0] free_count[2*PHY_LEAVES];
    logic [PW-1:0] free_ids[2*PHY_LEAVES][LANES];
    wire [LANES-1:0] writer, offered_writer;
    wire [CW-1:0] writer_rank[LANES];
    assign o_ready=ready_phy;
    always_comb begin
        free_count[0]='0;
        for(int j=0;j<LANES;j++) free_ids[0][j]='0;
        for(int p=0;p<PHY_LEAVES;p++) begin
            free_count[PHY_LEAVES+p]='0;
            for(int j=0;j<LANES;j++) free_ids[PHY_LEAVES+p][j]='0;
            if(p>0 && p<PHY) begin
                free_count[PHY_LEAVES+p]=CW'(free_phy[p]);
                if(free_phy[p]) free_ids[PHY_LEAVES+p][0]=PW'(p);
            end
        end
        for(int n=PHY_LEAVES-1;n>0;n--) begin
            automatic logic [CW:0] total={1'b0,free_count[2*n]}+{1'b0,free_count[2*n+1]};
            free_count[n]=total>(CW+1)'(LANES) ? CW'(LANES) : CW'(total);
            for(int j=0;j<LANES;j++) begin
                free_ids[n][j]='0;
                if(j<int'(free_count[2*n])) free_ids[n][j]=free_ids[2*n][j];
                else if(j-int'(free_count[2*n])<int'(free_count[2*n+1]))
                    free_ids[n][j]=free_ids[2*n+1][j-int'(free_count[2*n])];
            end
        end
    end
    function automatic [CW-1:0] writer_count(input logic [LANES-1:0] mask);
        logic [CW-1:0] tree[2*LANE_LEAVES];
        tree[0]='0;
        for(int p=0;p<LANE_LEAVES;p++) begin
            tree[LANE_LEAVES+p]='0;
            if(p<LANES) tree[LANE_LEAVES+p]=CW'(mask[p]);
        end
        for(int n=LANE_LEAVES-1;n>0;n--) tree[n]=tree[2*n]+tree[2*n+1];
        return tree[1];
    endfunction
    typedef struct packed { logic valid; logic [PW-1:0] phy; } mapping_choice_t;
    function automatic [PW-1:0] forward_mapping(input logic [AW-1:0] arch,
        input logic [PW-1:0] base, input logic [LANES-1:0] candidates);
        mapping_choice_t tree[2*LANE_LEAVES];
        tree[0]='0;
        for(int p=0;p<LANE_LEAVES;p++) begin
            tree[LANE_LEAVES+p]='0;
            if(p<LANES) begin
                tree[LANE_LEAVES+p].valid=candidates[p] && i_rd[p*AW+:AW]==arch;
                tree[LANE_LEAVES+p].phy=o_new[p*PW+:PW];
            end
        end
        // The right subtree contains later lanes: nearest prior writer wins.
        for(int n=LANE_LEAVES-1;n>0;n--)
            tree[n]=tree[2*n+1].valid ? tree[2*n+1] : tree[2*n];
        return tree[1].valid ? tree[1].phy : base;
    endfunction
    for(genvar l=0;l<LANES;l++) begin : G_LANE
        wire [LANES-1:0] prior_writers, prior_offers;
        for(genvar p=0;p<LANES;p++) begin : G_PRIOR
            assign prior_writers[p]=(p<l) && writer[p];
            assign prior_offers[p]=(p<l) && offered_writer[p];
        end
        assign writer[l]=i_valid[l] && i_write[l] && i_rd[l*AW+:AW]!=0;
        assign writer_rank[l]=writer_count(prior_writers);
        assign offered_writer[l]=writer[l] && writer_rank[l]<free_count[1];
        assign o_available[l]=!writer[l] || offered_writer[l];
        assign o_new[l*PW+:PW]=offered_writer[l] ? free_ids[1][int'(writer_rank[l])] : PW'(0);
        // Registered map reads occur in parallel. Tentative forwarding follows
        // valid/available writers, as before; i_allocate only commits state.
        assign o_old[l*PW+:PW]=forward_mapping(i_rd[l*AW+:AW],map[i_rd[l*AW+:AW]],prior_offers);
        assign o_rs1[l*PW+:PW]=forward_mapping(i_rs1[l*AW+:AW],map[i_rs1[l*AW+:AW]],prior_offers);
        assign o_rs2[l*PW+:PW]=forward_mapping(i_rs2[l*AW+:AW],map[i_rs2[l*AW+:AW]],prior_offers);
    end
    always_ff @(posedge clk or negedge reset_n) begin
        if(!reset_n) begin
            for(int a=0;a<ARCH;a++) map[a]<='0;
            free_phy<={PHY{1'b1}} & ~PHY'(1); ready_phy<='1;
        end else begin
            for(int r=0;r<RESULTS;r++) if(i_done[r]) ready_phy[i_done_phy[r*PW+:PW]]<=1;
            for(int l=0;l<LANES;l++) if(i_allocate[l] && i_write[l] && i_rd[l*AW+:AW]!=0) begin
                map[i_rd[l*AW+:AW]]<=o_new[l*PW+:PW];
                free_phy[o_new[l*PW+:PW]]<=0; ready_phy[o_new[l*PW+:PW]]<=0;
            end
            for(int r=0;r<RETURNS;r++) if(i_free_old[r] && i_old_phy[r*PW+:PW]!=0) free_phy[i_old_phy[r*PW+:PW]]<=1;
            if(i_undo && i_undo_arch!=0) begin
                map[i_undo_arch]<=i_undo_old;
                if(i_undo_new!=0) begin free_phy[i_undo_new]<=1; ready_phy[i_undo_new]<=0; end
            end
            free_phy[0]<=0; ready_phy[0]<=1; map[0]<='0;
        end
    end
    // synthesis translate_off
    always @(posedge clk) if(reset_n) begin
        assert(!((|i_allocate) && i_undo));
        for(int l=0;l<LANES;l++) if(i_allocate[l] && i_write[l] && i_rd[l*AW+:AW]!=0) begin
            assert(o_available[l] && free_phy[o_new[l*PW+:PW]]);
            for(int p=0;p<l;p++) if(i_allocate[p] && i_write[p] && i_rd[p*AW+:AW]!=0)
                assert(o_new[p*PW+:PW]!=o_new[l*PW+:PW]);
        end
        for(int r=0;r<RETURNS;r++) if(i_free_old[r] && i_old_phy[r*PW+:PW]!=0) assert(!free_phy[i_old_phy[r*PW+:PW]]);
        if(i_undo && i_undo_new!=0) assert(!free_phy[i_undo_new]);
    end
    // synthesis translate_on
endmodule
