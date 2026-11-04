`timescale 1ns/1ps
module tb_gen3_util;
    parameter int N=8, BANKS=3, ROWS=5;
    localparam int CW=$clog2(N+1), IW=N>1?$clog2(N):1,
        SLOTS=BANKS*ROWS, SW=SLOTS>1?$clog2(SLOTS):1, WIDTH=17;
    logic [N-1:0] mask;
    logic [IW-1:0] head;
    wire [N*CW-1:0] ranks;
    wire [CW-1:0] count;
    logic [N*WIDTH-1:0] data;
    wire [WIDTH-1:0] gathered;
    logic [SLOTS*WIDTH-1:0] bank_data;
    logic [SW-1:0] slot;
    wire [WIDTH-1:0] bank_read;
    integer cases=0;
    oryukdo_gen3_ring_rank #(.N(N)) rank_dut(.i_valid(mask),.i_head(head),.o_rank(ranks),.o_count(count));
    oryukdo_gen3_onehot_mux #(.N(N),.WIDTH(WIDTH)) mux_dut(.i_select(mask),.i_data(data),.o_data(gathered));
    oryukdo_gen3_banked_read #(.BANKS(BANKS),.ROWS(ROWS),.WIDTH(WIDTH)) read_dut(.i_data(bank_data),.i_slot(slot),.o_data(bank_read));
    initial begin
        mask=0;head=0;data=0;bank_data=0;slot=0;
        for(int p=0;p<N;p++) data[p*WIDTH+:WIDTH]=WIDTH'((p+1)*1597);
        for(int p=0;p<SLOTS;p++) bank_data[p*WIDTH+:WIDTH]=WIDTH'((p+1)*3191);
        for(int m=0;m<(1<<N);m++) for(int h=0;h<N;h++) begin
            automatic int prefix=0;
            automatic logic [WIDTH-1:0] expected=0;
            mask=N'(m); head=IW'(h); #1;
            for(int k=0;k<N;k++) begin
                automatic int p=(h+k)%N;
                assert(int'(ranks[p*CW+:CW])==prefix) else $fatal(1,"rank mask=%h head=%0d lane=%0d",mask,h,p);
                if(mask[p]) begin prefix++; expected|=data[p*WIDTH+:WIDTH]; end
            end
            assert(int'(count)==prefix && gathered==expected);cases++;
        end
        for(int p=0;p<(1<<SW);p++) begin
            slot=SW'(p);#1;
            assert(bank_read==((p<SLOTS)?bank_data[p*WIDTH+:WIDTH]:WIDTH'(0))) else $fatal(1,"bank read slot=%0d",p);
            cases++;
        end
        $display("PASS gen3 util N=%0d BANKS=%0d ROWS=%0d cases=%0d",N,BANKS,ROWS,cases);$finish;
    end
endmodule
