`timescale 1ns/1ps
// Shared fixed-wire prefix network. Rank is exclusive and measured from head;
// payload never rotates through a variable-index crossbar.
module oryukdo_gen3_ring_rank #(
    parameter int N=8, CW=$clog2(N+1),
    localparam int IW=N>1?$clog2(N):1, STAGES=$clog2(N)
)(
    input wire [N-1:0] i_valid,
    input wire [IW-1:0] i_head,
    output wire [N*CW-1:0] o_rank,
    output wire [CW-1:0] o_count
);
    logic [CW-1:0] prefix[STAGES+1][N];
    wire [CW-1:0] before_head;
    always_comb begin
        for(int p=0;p<N;p++) prefix[0][p]=CW'(i_valid[p]);
        for(int s=0;s<STAGES;s++) for(int p=0;p<N;p++) begin
            prefix[s+1][p]=prefix[s][p];
            if(p>=(1<<s)) prefix[s+1][p]=prefix[s][p]+prefix[s][p-(1<<s)];
        end
    end
    assign o_count=prefix[STAGES][N-1];
    assign before_head=prefix[STAGES][i_head]-CW'(i_valid[i_head]);
    for(genvar p=0;p<N;p++) begin : G_RANK
        assign o_rank[p*CW+:CW]=prefix[STAGES][p]-CW'(i_valid[p])-before_head+
            ((p<int'(i_head))?o_count:CW'(0));
    end
endmodule

// Balanced masked OR for a one-hot source. Selection and payload gathering
// occur together, without first encoding a binary source index.
module oryukdo_gen3_onehot_mux #(
    parameter int N=8, WIDTH=32, localparam int LEAVES=1<<$clog2(N)
)(input wire [N-1:0] i_select, input wire [N*WIDTH-1:0] i_data,
  output wire [WIDTH-1:0] o_data);
    logic [WIDTH-1:0] tree[2*LEAVES];
    always_comb begin
        tree[0]='0;
        for(int p=0;p<LEAVES;p++) begin
            tree[LEAVES+p]='0;
            if(p<N) tree[LEAVES+p]=i_data[p*WIDTH+:WIDTH] & {WIDTH{i_select[p]}};
        end
        for(int p=LEAVES-1;p>0;p--) tree[p]=tree[2*p]|tree[2*p+1];
    end
    assign o_data=tree[1];
endmodule

// Narrow field reads are selected inside each window, then across windows.
// This describes read topology, not an inferred multi-port block RAM.
module oryukdo_gen3_banked_read #(
    parameter int BANKS=8, ROWS=16, WIDTH=32,
    localparam int SLOTS=BANKS*ROWS, SW=SLOTS>1?$clog2(SLOTS):1,
    localparam int RW=ROWS>1?$clog2(ROWS):1
)(input wire [SLOTS*WIDTH-1:0] i_data, input wire [SW-1:0] i_slot,
  output wire [WIDTH-1:0] o_data);
    wire [RW-1:0] row_index=RW'(int'(i_slot)%ROWS);
    wire [BANKS-1:0] selected;
    wire [BANKS*WIDTH-1:0] bank_data;
    for(genvar b=0;b<BANKS;b++) begin : G_BANK
        wire [WIDTH-1:0] rows[ROWS];
        for(genvar r=0;r<ROWS;r++) assign rows[r]=i_data[(b*ROWS+r)*WIDTH+:WIDTH];
        assign selected[b]=int'(i_slot)/ROWS==b && int'(i_slot)<SLOTS;
        assign bank_data[b*WIDTH+:WIDTH]=rows[row_index];
    end
    oryukdo_gen3_onehot_mux #(.N(BANKS),.WIDTH(WIDTH)) U_BANK (
        .i_select(selected),.i_data(bank_data),.o_data(o_data));
endmodule
