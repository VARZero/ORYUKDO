`timescale 1ns/1ps
module tb_gen3_lsq_multi;
    localparam int DEPTH=8,SLOTS=8,TOKEN_W=8,ADDR_W=32,DATA_W=32,BYTES=4;
    localparam int ALLOC_LANES=3,AGU_LANES=2,COMPLETE_LANES=2,OUTSTANDING=3,ID_W=2;
    logic  clk;
    logic  reset_n;
    logic [ALLOC_LANES-1:0] i_reserve;
    logic [ALLOC_LANES-1:0] i_allocate;
    logic [ALLOC_LANES-1:0] i_store;
    logic [ALLOC_LANES*TOKEN_W-1:0] i_token;
    logic [ALLOC_LANES-1:0] o_allocate_ready;
    logic [SLOTS-1:0] i_kill;
    logic [SLOTS-1:0] i_confirm;
    logic [SLOTS-1:0] i_safe;
    logic  o_kill_drained;
    logic  o_confirmed_empty;
    logic [AGU_LANES-1:0] i_agu_valid;
    logic [AGU_LANES-1:0] o_agu_ready;
    logic [AGU_LANES*TOKEN_W-1:0] i_agu_token;
    logic [AGU_LANES*ADDR_W-1:0] i_agu_address;
    logic [AGU_LANES*ADDR_W-1:0] i_agu_tval;
    logic [AGU_LANES*DATA_W-1:0] i_agu_data;
    logic [AGU_LANES*BYTES-1:0] i_agu_mask;
    logic [AGU_LANES-1:0] i_agu_nonspec;
    logic [AGU_LANES-1:0] i_agu_fault;
    logic [AGU_LANES*5-1:0] i_agu_cause;
    logic  o_serial_valid;
    logic [TOKEN_W-1:0] o_serial_token;
    logic [COMPLETE_LANES-1:0] o_complete_valid;
    logic [COMPLETE_LANES-1:0] i_complete_ready;
    logic [COMPLETE_LANES*TOKEN_W-1:0] o_complete_token;
    logic [COMPLETE_LANES*DATA_W-1:0] o_complete_data;
    logic [COMPLETE_LANES*ADDR_W-1:0] o_complete_tval;
    logic [COMPLETE_LANES-1:0] o_complete_fault;
    logic [COMPLETE_LANES*5-1:0] o_complete_cause;
    logic  o_request_valid;
    logic  i_request_ready;
    logic  o_request_store;
    logic [ID_W-1:0] o_request_id;
    logic [ADDR_W-1:0] o_request_address;
    logic [DATA_W-1:0] o_request_data;
    logic [BYTES-1:0] o_request_mask;
    logic  i_response_valid;
    logic  o_response_ready;
    logic [ID_W-1:0] i_response_id;
    logic [DATA_W-1:0] i_response_data;
    logic  i_response_fault;
    logic [4:0] i_response_cause;
    logic  o_error_valid;
    logic  i_error_ready;
    logic [ADDR_W-1:0] o_error_address;
    logic [4:0] o_error_cause;
    `ORYUKDO_GEN3_LSQ #(.DEPTH(DEPTH),.SLOTS(SLOTS),.TOKEN_W(TOKEN_W),.ALLOC_LANES(ALLOC_LANES),
        .AGU_LANES(AGU_LANES),.COMPLETE_LANES(COMPLETE_LANES),.OUTSTANDING(OUTSTANDING),.TAGGED_RESPONSES(1)) dut (.*);
    logic [255:0] done_seen;
    logic [31:0] done_data[256];
    integer complete_peak;
    integer id0,id1,id2;
    always #5 clk=~clk;
    always @(posedge clk) begin
        if(!reset_n) begin done_seen='0; complete_peak=0; for(int n=0;n<256;n++) done_data[n]=0; end
        else begin
            if($countones(o_complete_valid)>complete_peak) complete_peak=$countones(o_complete_valid);
            for(int c=0;c<COMPLETE_LANES;c++) if(o_complete_valid[c] && i_complete_ready[c]) begin
                assert(!done_seen[o_complete_token[c*TOKEN_W+:TOKEN_W]]) else $fatal(1,"duplicate completion");
                done_seen[o_complete_token[c*TOKEN_W+:TOKEN_W]]=1;
                done_data[o_complete_token[c*TOKEN_W+:TOKEN_W]]=o_complete_data[c*32+:32];
            end
        end
    end
    task automatic tick(input int n=1); repeat(n) @(negedge clk); endtask
    task automatic reserve(input int t0,t1,t2,input logic [2:0] stores);
        i_reserve=3'b001 | (t1>=0 ? 3'b010:0) | (t2>=0 ? 3'b100:0);
        i_token={8'(t2),8'(t1),8'(t0)}; i_store=stores;
        #1; while((o_allocate_ready & i_reserve)!=i_reserve) tick();
        i_allocate=i_reserve; tick(); i_allocate=0; i_reserve=0;
    endtask
    task automatic agu(input int t0,addr0,input logic [31:0] d0,input logic [3:0] mask0,
                       input int t1=-1,addr1=0,input logic [31:0] d1=0,input logic [3:0] mask1=4'b1111);
        i_agu_valid=t1<0?2'b01:2'b11; i_agu_token={8'(t1),8'(t0)};
        i_agu_address={32'(addr1),32'(addr0)}; i_agu_tval=i_agu_address; i_agu_data={d1,d0}; i_agu_mask={mask1,mask0};
        #1; while((o_agu_ready & i_agu_valid)!=i_agu_valid) tick(); tick(); i_agu_valid=0;
    endtask
    task automatic take(input bit store,input int address,output integer id);
        while(!o_request_valid) tick();
        assert(o_request_store==store && o_request_address==32'(address)) else $fatal(1,"wrong request %h",o_request_address);
        id=int'(o_request_id); i_request_ready=1; tick(); i_request_ready=0;
    endtask
    task automatic respond(input int id,input logic [31:0] data);
        i_response_valid=1; i_response_id=ID_W'(id); i_response_data=data;
        #1; while(!o_response_ready) tick(); tick(); i_response_valid=0;
    endtask
    task automatic wait_done(input int token); while(!done_seen[token]) tick(); endtask
    initial begin
        clk='0;
        reset_n='0;
        i_reserve='0;
        i_allocate='0;
        i_store='0;
        i_token='0;
        i_kill='0;
        i_confirm='0;
        i_safe='0;
        i_agu_valid='0;
        i_agu_token='0;
        i_agu_address='0;
        i_agu_tval='0;
        i_agu_data='0;
        i_agu_mask='0;
        i_agu_nonspec='0;
        i_agu_fault='0;
        i_agu_cause='0;
        i_complete_ready='0;
        i_request_ready='0;
        i_response_valid='0;
        i_response_id='0;
        i_response_data='0;
        i_response_fault='0;
        i_response_cause='0;
        i_error_ready='0;
        tick(3); reset_n=1; tick();
        reserve(0,1,2,3'b011);
        agu(0,'h100,32'haabbccdd,4'b1111,1,'h101,32'h1122,4'b0011);
        while(o_complete_valid!=2'b11) tick();
        tick(4); assert(o_complete_valid==2'b11 && o_complete_token==16'h0100);
        i_complete_ready=1; tick(); i_complete_ready=0;
        agu(2,'h100,0,4'b1111);
        while(o_complete_valid!=2'b11) tick();
        assert(o_complete_token[15:8]==1 && o_complete_token[7:0]==2);
        assert(o_complete_data[31:0]==32'haa1122dd);
        i_complete_ready='1; wait_done(2); wait_done(1);
        i_confirm=8'b11; tick(); i_confirm=0;
        take(1,'h100,id0); take(1,'h101,id1);
        assert(id0!=id1 && !o_confirmed_empty);
        respond(id1,0); tick(2); assert(!o_confirmed_empty);
        respond(id0,0); tick(5); assert(o_confirmed_empty);
        // Three concurrent loads, responses in reverse order, with two killed.
        reserve(3,4,5,0); agu(3,'h200,0,15,4,'h204,0,15); agu(5,'h208,0,15);
        take(0,'h200,id0); take(0,'h204,id1); take(0,'h208,id2);
        assert(id0!=id1 && id1!=id2 && id0!=id2);
        i_kill=8'b00110000; tick(3); assert(!o_kill_drained);
        respond(id2,32'hcc); tick(2); assert(!o_kill_drained && !done_seen[5]);
        respond(id0,32'haa); wait_done(3); assert(done_data[3]==32'haa && !o_kill_drained);
        respond(id1,32'hbb); tick(5); assert(o_kill_drained && !done_seen[4] && !done_seen[5]); i_kill=0;
        // Unknown addresses are not assumed independent. Once addresses are
        // known, distinct Loads overlap and may complete in reverse order.
        reserve(8,9,-1,0); agu(9,'h304,0,15); tick(5); assert(!o_request_valid);
        agu(8,'h300,0,15); take(0,'h300,id0); take(0,'h304,id1);
        respond(id1,32'h99); wait_done(9); assert(!done_seen[8] && done_data[9]==32'h99);
        respond(id0,32'h88); wait_done(8); tick(5);
        // Same-address reads must retain order even in tagged-response mode.
        reserve(10,11,-1,0); agu(10,'h400,0,15,11,'h400,0,15);
        take(0,'h400,id0); tick(5); assert(!o_request_valid);
        respond(id0,32'ha0); wait_done(10); take(0,'h400,id1); respond(id1,32'hb0);
        wait_done(11); assert(done_data[10]==32'ha0 && done_data[11]==32'hb0);
        tick(5); assert(complete_peak==2);
        // Duplicate AGUs must accept only the first active port; subsequent
        // slot generations replace the lookup without losing a confirmed Store.
        reserve(16,17,-1,3'b001);
        i_agu_valid=2'b11; i_agu_token={8'd16,8'd16};
        i_agu_address={32'h600,32'h500};i_agu_tval=i_agu_address;
        i_agu_data={32'hbad,32'h12345678};i_agu_mask='1;
        #1;assert(o_agu_ready==2'b01);tick();i_agu_valid=0;wait_done(16);
        agu(17,'h500,0,15);wait_done(17);assert(done_data[17]==32'h12345678);
        i_confirm=1;tick();i_confirm=0;take(1,'h500,id0);
        reserve(24,-1,-1,0);
        i_agu_valid=2'b11;i_agu_token={8'd24,8'd16};
        i_agu_address={32'h504,32'hbad};i_agu_tval=i_agu_address;i_agu_data=0;i_agu_mask='1;
        #1;assert(o_agu_ready==2'b10) else $fatal(1,"stale AGU accepted/new generation lost");
        tick();i_agu_valid=0;take(0,'h504,id1);
        respond(id1,32'hbeef);wait_done(24);assert(done_data[24]==32'hbeef && !o_confirmed_empty);
        i_kill=1;tick();respond(id0,0);tick(5);i_kill=0;
        assert(o_confirmed_empty && o_kill_drained);
        $display("PASS gen3 multi LSQ: 3-wide reservation, 2 AGUs, 2 completions, 3 transactions, reverse responses and killed response drain"); $finish;
    end
    initial begin #100000; $fatal(1,"multi LSQ timeout"); end
endmodule
