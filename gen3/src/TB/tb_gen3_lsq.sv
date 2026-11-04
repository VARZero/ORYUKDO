`timescale 1ns/1ps
module tb_gen3_lsq;
    localparam int DEPTH=4,SLOTS=8,TOKEN_W=8,ADDR_W=32,DATA_W=32,BYTES=4;
    logic  clk;
    logic  reset_n;
    logic  i_allocate;
    logic  i_store;
    logic [TOKEN_W-1:0] i_token;
    logic  o_allocate_ready;
    logic [SLOTS-1:0] i_kill;
    logic [SLOTS-1:0] i_confirm;
    logic [SLOTS-1:0] i_safe;
    logic  o_kill_drained;
    logic  o_confirmed_empty;
    logic  i_agu_valid;
    logic  o_agu_ready;
    logic [TOKEN_W-1:0] i_agu_token;
    logic [ADDR_W-1:0] i_agu_address, i_agu_tval;
    logic [DATA_W-1:0] i_agu_data;
    logic [BYTES-1:0] i_agu_mask;
    logic  i_agu_nonspec;
    logic  i_agu_fault;
    logic [4:0] i_agu_cause;
    logic  o_serial_valid;
    logic [TOKEN_W-1:0] o_serial_token;
    logic  o_complete_valid;
    logic  i_complete_ready;
    logic [TOKEN_W-1:0] o_complete_token;
    logic [DATA_W-1:0] o_complete_data;
    logic [ADDR_W-1:0] o_complete_tval;
    logic  o_complete_fault;
    logic [4:0] o_complete_cause;
    logic  o_request_valid;
    logic  i_request_ready;
    logic  o_request_store;
    logic [ADDR_W-1:0] o_request_address;
    logic [DATA_W-1:0] o_request_data;
    logic [BYTES-1:0] o_request_mask;
    logic  i_response_valid;
    logic  o_response_ready;
    logic [DATA_W-1:0] i_response_data;
    logic  i_response_fault;
    logic [4:0] i_response_cause;
    logic  o_error_valid;
    logic  i_error_ready;
    logic [ADDR_W-1:0] o_error_address;
    logic [4:0] o_error_cause;
    logic i_reserve=1;
    logic [0:0] o_request_id, i_response_id=0;
    `ORYUKDO_GEN3_LSQ #(.DEPTH(DEPTH),.SLOTS(SLOTS),.TOKEN_W(TOKEN_W),.OUTSTANDING(1)) dut (.*);
    always #5 clk=~clk;
    task automatic tick(input int n=1); repeat(n) @(negedge clk); endtask
    task automatic allocate(input int token,input bit store);
        while(!o_allocate_ready) tick();
        i_allocate=1; i_store=store; i_token=TOKEN_W'(token); tick(); i_allocate=0;
    endtask
    task automatic prepare(input int token,address,input logic [31:0] data,input logic [3:0] mask,input bit fault=0);
        i_agu_valid=1; i_agu_token=TOKEN_W'(token); i_agu_address=address; i_agu_tval=address; i_agu_data=data; i_agu_mask=mask; i_agu_fault=fault; i_agu_cause=7;
        #1; while(!o_agu_ready) tick(); tick(); i_agu_valid=0;
    endtask
    task automatic done(input int token,input logic [31:0] data,input bit check_data=0,input bit fault=0);
        while(!o_complete_valid) tick();
        assert(o_complete_token==TOKEN_W'(token) && o_complete_fault==fault) else $fatal(1,"bad completion token/fault");
        if(check_data) assert(o_complete_data==data) else $fatal(1,"bad byte forwarding: %h",o_complete_data);
        tick(3); assert(o_complete_valid && o_complete_token==TOKEN_W'(token));
        i_complete_ready=1; tick(); i_complete_ready=0;
    endtask
    task automatic accept_request(input bit store,input int address);
        while(!o_request_valid) tick();
        assert(o_request_store==store && o_request_address==ADDR_W'(address));
        i_request_ready=1; tick(); i_request_ready=0;
    endtask
    task automatic response(input bit fault=0);
        i_response_valid=1; i_response_fault=fault; i_response_data=32'h1234; i_response_cause=7;
        #1; while(!o_response_ready) tick(); tick(); i_response_valid=0;
    endtask
    initial begin
        clk='0;
        reset_n='0;
        i_allocate='0;
        i_store='0;
        i_token='0;
        i_kill='0;
        i_confirm='0;
        i_safe='0;
        i_agu_valid='0;
        i_agu_token='0;
        i_agu_address='0; i_agu_tval='0;
        i_agu_data='0;
        i_agu_mask='0;
        i_agu_nonspec='0;
        i_agu_fault='0;
        i_agu_cause='0;
        i_complete_ready='0;
        i_request_ready='0;
        i_response_valid='0;
        i_response_data='0;
        i_response_fault='0;
        i_response_cause='0;
        i_error_ready='0;
        tick(3); reset_n=1; tick();
        allocate(0,1); allocate(1,1); allocate(2,0);
        prepare(0,'h100,32'haabbccdd,4'b1111); done(0,0);
        // Unknown older Store address must hold the younger Load.
        prepare(2,'h100,0,4'b1111); tick(8); assert(!o_complete_valid && !o_request_valid);
        prepare(1,'h101,32'h1122,4'b0011); done(1,0); done(2,32'haa1122dd,1);
        assert(!o_request_valid) else $fatal(1,"unconfirmed store escaped");
        i_confirm=8'b00000011; tick(); i_confirm=0;
        while(!o_request_valid) tick();
        tick(4); assert(o_request_valid && o_request_address=='h100 && o_request_data==32'haabbccdd);
        // FDU slot zero is reused while its old confirmed write still waits.
        allocate(8,1); prepare(8,'h200,32'hdeadbeef,4'b1111); done(8,0);
        i_kill=8'b1; tick(3); assert(o_request_valid && o_request_address=='h100 && o_kill_drained);
        accept_request(1,'h100); tick(8); assert(!o_confirmed_empty); response();
        accept_request(1,'h101); response(1);
        tick(2); assert(o_error_valid && o_error_address=='h101 && o_error_cause==7);
        tick(4); assert(o_error_valid); i_error_ready=1; tick(); i_error_ready=0;
        i_kill=0; tick(8); assert(o_confirmed_empty);
        // Kill an already asserted, stalled read request: preserve bus payload
        // and consume its eventual response before acknowledging cleanup.
        allocate(3,0); prepare(3,'h300,0,4'b1111);
        while(!o_request_valid) tick();
        i_kill=8'b00001000; tick(3); assert(!o_kill_drained && o_request_valid && o_request_address=='h300);
        accept_request(0,'h300); tick(5); assert(!o_kill_drained);
        response(); tick(5); assert(o_kill_drained && !o_complete_valid); i_kill=0;
        allocate(4,1); prepare(4,'h400,0,4'b1111,1); done(4,0,0,1);
        assert(o_complete_tval=='h400); tick(4); assert(!o_request_valid);
        $display("PASS gen3 LSQ byte forwarding, retained stores, killed bus and errors"); $finish;
    end
    initial begin #100000; $fatal(1,"LSQ timeout"); end
endmodule
