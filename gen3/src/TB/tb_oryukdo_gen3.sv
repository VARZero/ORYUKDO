`timescale 1ns/1ps
module tb_oryukdo_gen3;
    integer TEST;
    parameter int WINDOWS=4, WINDOW_SIZE=8, PHY=24, LSQ_DEPTH=8;
    localparam int PC_W=32,DATA_W=32,IMM_W=32,UOP_W=5,ARCH=8,PATHS=3,EX_LANES=3,GEN_W=8,EPOCH_W=8;
    localparam int SLOTS=WINDOWS*WINDOW_SIZE,SW=$clog2(SLOTS),TW=SW+GEN_W,FW=$clog2(WINDOWS),AW=$clog2(ARCH),PW=$clog2(PHY),XW=2;
    localparam int EX_W=PC_W+TW+FW+XW+UOP_W+IMM_W+3*PW,RESULTS=EX_LANES+1;
    logic  clk;
    logic  reset_n;
    logic [PC_W-1:0] i_reset_pc;
    logic [PC_W-1:0] o_fetch_pc;
    logic [EPOCH_W-1:0] o_fetch_epoch;
    logic  i_decode_valid;
    logic  o_decode_ready;
    logic [EPOCH_W-1:0] i_decode_epoch;
    logic [PC_W-1:0] i_decode_pc;
    logic [XW-1:0] i_decode_path;
    logic [UOP_W-1:0] i_decode_uop;
    logic [IMM_W-1:0] i_decode_imm;
    logic [AW-1:0] i_decode_rd;
    logic [AW-1:0] i_decode_rs1;
    logic [AW-1:0] i_decode_rs2;
    logic  i_decode_write;
    logic  i_decode_control;
    logic  i_decode_memory;
    logic  i_decode_store;
    logic  i_decode_csr;
    logic  i_decode_end;
    logic  i_decode_fault;
    logic [4:0] i_decode_cause;
    logic [PC_W-1:0] i_decode_tval;
    logic [EX_LANES-1:0] o_ex_valid;
    logic [EX_LANES-1:0] i_ex_ready;
    logic [EX_LANES*EX_W-1:0] o_ex_data;
    logic [EX_LANES*TW-1:0] o_ex_token;
    logic [EX_LANES-1:0] o_ex_memory;
    logic [EX_LANES-1:0] o_ex_store;
    logic [EX_LANES-1:0] o_ex_csr;
    logic [EX_LANES-1:0] i_result_valid;
    logic [EX_LANES-1:0] i_result_fault;
    logic [EX_LANES*TW-1:0] i_result_token;
    logic [EX_LANES*DATA_W-1:0] i_result_data;
    logic [EX_LANES*PC_W-1:0] i_result_next;
    logic [EX_LANES*PC_W-1:0] i_result_tval;
    logic [EX_LANES*5-1:0] i_result_cause;
    logic [EX_LANES-1:0] o_result_ready;
    logic [EX_LANES-1:0] i_cancel_valid;
    logic [EX_LANES*TW-1:0] i_cancel_token;
    logic [RESULTS-1:0] o_wb_valid;
    logic [RESULTS*PW-1:0] o_wb_phy;
    logic [RESULTS*DATA_W-1:0] o_wb_data;
    logic [RESULTS*UOP_W-1:0] o_wb_uop;
    logic [SLOTS-1:0] o_kill;
    logic  i_agu_valid;
    logic [TW-1:0] i_agu_token;
    logic  i_interrupt;
    logic [4:0] i_interrupt_cause;
    logic [PC_W-1:0] i_trap_vector;
    logic  o_redirect;
    logic  o_trap;
    logic  o_trap_interrupt;
    logic [PC_W-1:0] o_redirect_pc;
    logic [PC_W-1:0] o_trap_pc;
    logic [PC_W-1:0] o_trap_tval;
    logic [4:0] o_trap_cause;
    logic  o_window_confirm;
    logic [FW-1:0] o_confirm_window;
    logic  o_recovering;
    logic  o_agu_ready;
    logic [PC_W-1:0] i_agu_address, i_agu_tval;
    logic [DATA_W-1:0] i_agu_data;
    logic [DATA_W/8-1:0] i_agu_mask;
    logic  i_agu_nonspec;
    logic  i_agu_fault;
    logic [4:0] i_agu_cause;
    logic  o_mem_valid;
    logic  o_mem_store;
    logic  i_mem_ready;
    logic [PC_W-1:0] o_mem_address;
    logic [DATA_W-1:0] o_mem_data;
    logic [DATA_W/8-1:0] o_mem_mask;
    logic  i_mem_response_valid;
    logic  o_mem_response_ready;
    logic [DATA_W-1:0] i_mem_response_data;
    logic  i_mem_response_fault;
    logic [4:0] i_mem_response_cause;
    logic  o_system_error_valid;
    logic  i_system_error_ready;
    logic [PC_W-1:0] o_system_error_address;
    logic [4:0] o_system_error_cause;
    oryukdo_gen3_scheduler #(.ARCH(ARCH),.PHY(PHY),.WINDOWS(WINDOWS),.WINDOW_SIZE(WINDOW_SIZE),
        .DECODE(1),.DISPATCH(1),.RETURNS(1),.EX_LANES(EX_LANES),.PATH_LANES('{1,1,1}),.MEM_OUTSTANDING(1),
        .GEN_W(GEN_W),.EPOCH_W(EPOCH_W),.ENTRIES(16),.LSQ_DEPTH(LSQ_DEPTH),.RS_DEPTH(8)) dut (.*);
    always #5 clk=~clk;
    logic [0:0] o_mem_id, i_mem_response_id=0;
    integer cycle, traps, stores, confirms, error_count;
    logic [31:0] prf[PHY], memory[256];
    logic [PW-1:0] last_phy[ARCH];
    logic [31:0] trap_pc_seen;
    logic trap_irq_seen;
    integer issued_count[256];
    typedef struct packed {
        logic valid, mem, store, fault, nonspec;
        logic [TW-1:0] token;
        logic [31:0] pc, data, next_pc, address;
        integer due;
    } pending_t;
    pending_t pending[128];
    integer selected_result[EX_LANES], selected_cancel[EX_LANES], selected_agu;
    integer bus_due, branch_due;
    logic bus_pending, bus_write;
    logic [31:0] bus_addr, bus_value;
    logic [3:0] bus_mask;
    integer error_hold;
    always @(negedge clk) begin
        i_result_valid='0; i_cancel_valid='0; i_agu_valid=0; i_mem_response_valid=0;
        i_mem_ready=reset_n && (cycle%4!=0); i_system_error_ready=cycle%7==0;
        selected_agu=-1;
        for(int r=0;r<EX_LANES;r++) begin selected_result[r]=-1; selected_cancel[r]=-1; end
        if(reset_n) begin
            if(TEST==14) for(int p=0;p<128;p++) if(pending[p].valid && o_kill[pending[p].token[SW-1:0]]) begin
                for(int r=0;r<EX_LANES;r++) if(selected_cancel[r]<0) begin
                    selected_cancel[r]=p; i_cancel_valid[r]=1; i_cancel_token[r*TW+:TW]=pending[p].token;
                    break;
                end
            end
            for(int p=0;p<128;p++) if(pending[p].valid && pending[p].due<=cycle &&
                !(TEST==14 && o_kill[pending[p].token[SW-1:0]])) begin
                if(pending[p].mem) begin
                    if(selected_agu<0) begin
                        selected_agu=p; i_agu_valid=1; i_agu_token=pending[p].token;
                        i_agu_address=pending[p].address; i_agu_tval=pending[p].address+((TEST==18)?32'h10000:0); i_agu_data=pending[p].data; i_agu_mask=4'b1111;
                        i_agu_fault=pending[p].fault; i_agu_nonspec=pending[p].nonspec; i_agu_cause=7;
                    end
                end else begin
                    for(int r=0;r<EX_LANES;r++) if(selected_result[r]<0) begin
                        selected_result[r]=p; i_result_valid[r]=1; i_result_token[r*TW +: TW]=pending[p].token;
                        i_result_data[r*32 +: 32]=pending[p].data; i_result_next[r*32 +: 32]=pending[p].next_pc;
                        i_result_fault[r]=pending[p].fault; i_result_cause[r*5 +: 5]=5'd2;
                        i_result_tval[r*32 +: 32]=32'hbad;
                        break;
                    end
                end
            end
            if(bus_pending && cycle>=bus_due) begin
                i_mem_response_valid=1; i_mem_response_data=memory[bus_addr/4];
                i_mem_response_fault=(TEST==6 && bus_write); i_mem_response_cause=7;
            end
        end
    end
    always @(posedge clk) begin
        if(!reset_n) begin
            cycle=0; traps=0; stores=0; confirms=0; error_count=0; bus_pending=0; bus_due=0;
            trap_pc_seen=0; trap_irq_seen=0;
            for(int p=0;p<128;p++) pending[p]='0;
            for(int p=0;p<PHY;p++) prf[p]=0;
            for(int a=0;a<ARCH;a++) last_phy[a]=0;
            for(int a=0;a<256;a++) begin memory[a]=32'h11110000+a; issued_count[a]=0; end
        end else begin
            cycle++;
            if($test$plusargs("TRACE")) begin
                if(dut.U_FCL.admit) $display("ALLOC %0d pc=%0d new=%0d old=%0d rs=%0d ready=%b",cycle,i_decode_pc,dut.U_FCL.new_phy,dut.U_FCL.old_phy,dut.U_FCL.rs1_phy,dut.o_phy_ready[dut.U_FCL.rs1_phy]);
                if(dut.o_dispatch_valid && dut.i_dispatch_ready) $display("DISP %0d pc=%0d ready=%b",cycle,dut.o_dispatch_data[0+:32],dut.o_dispatch_data[EX_W+:2]);
                for(int r=0;r<EX_LANES;r++) if(o_ex_valid[r] && i_ex_ready[r]) $display("ISSUE %0d pc=%0d phy=%0d src=%0d value=%0d",cycle,o_ex_data[r*EX_W+:32],o_ex_data[r*EX_W+EX_W-3*PW+:PW],o_ex_data[r*EX_W+EX_W-2*PW+:PW],prf[o_ex_data[r*EX_W+EX_W-2*PW+:PW]]);
                for(int r=0;r<RESULTS;r++) if(o_wb_valid[r]) $display("WB %0d phy=%0d data=%0d",cycle,o_wb_phy[r*PW+:PW],o_wb_data[r*32+:32]);
            end
            if(o_trap) begin traps++; trap_pc_seen=o_trap_pc; trap_irq_seen=o_trap_interrupt; end
            if(o_window_confirm) confirms++;
            if(o_system_error_valid && i_system_error_ready) error_count++;
            for(int r=0;r<RESULTS;r++) if(o_wb_valid[r]) begin
                assert(o_wb_phy[r*PW +: PW]!=0) else $fatal(1,"write P0");
                prf[o_wb_phy[r*PW +: PW]]=o_wb_data[r*32 +: 32];
            end
            for(int r=0;r<EX_LANES;r++) if(i_cancel_valid[r]) pending[selected_cancel[r]].valid=0;
            for(int r=0;r<EX_LANES;r++) if(i_result_valid[r] && o_result_ready[r]) pending[selected_result[r]].valid=0;
            if(i_agu_valid && o_agu_ready) pending[selected_agu].valid=0;
            if(i_mem_response_valid && o_mem_response_ready) begin
                bus_pending=0;
                if(bus_write && !i_mem_response_fault) for(int b=0;b<4;b++) if(bus_mask[b]) memory[bus_addr/4][8*b +: 8]=bus_value[8*b +: 8];
            end
            if(o_mem_valid && i_mem_ready) begin
                assert(!bus_pending) else $fatal(1,"overlapping bus requests");
                bus_pending=1; bus_write=o_mem_store; bus_addr=o_mem_address; bus_value=o_mem_data; bus_mask=o_mem_mask;
                bus_due=cycle+((TEST==6 || TEST==16)?80:12);
                if(o_mem_store) stores++;
            end
            for(int r=0;r<EX_LANES;r++) if(o_ex_valid[r] && i_ex_ready[r]) begin
                automatic int p=-1;
                automatic logic [EX_W-1:0] packet=o_ex_data[r*EX_W +: EX_W];
                automatic int pc=int'(packet[0 +: PC_W]);
                automatic int src1=int'(packet[EX_W-2*PW +: PW]);
                automatic int src2=int'(packet[EX_W-PW +: PW]);
                automatic logic [31:0] imm=packet[PC_W+TW+FW+XW+UOP_W +: IMM_W];
                for(int k=0;k<128;k++) if(p<0 && !pending[k].valid) p=k;
                assert(p>=0) else $fatal(1,"TB execution queue full");
                assert(src1<PHY && src2<PHY);
                issued_count[pc/4]++;
                assert(issued_count[pc/4]==1) else $fatal(1,"duplicate issue pc=%0d",pc);
                pending[p]='{valid:1'b1,mem:o_ex_memory[r],store:o_ex_store[r],fault:1'b0,nonspec:1'b0,
                    token:o_ex_token[r*TW +: TW],pc:32'(pc),data:prf[src1]+imm,next_pc:32'(pc+4),address:imm,due:cycle+3};
                if(o_ex_memory[r]) pending[p].data=prf[src2];
                if(TEST==1 || TEST==3 || TEST==8 || TEST==14 || TEST==15) begin
                    if(pc==8) begin pending[p].due=cycle+28; branch_due=cycle+28; pending[p].next_pc=128; pending[p].data=12; end
                    if(pc==20) pending[p].due=cycle+60;
                end
                if(TEST==2 && pc==8) begin pending[p].fault=1; pending[p].due=cycle+12; end
                if(TEST==15 && pc==12) pending[p].due=branch_due;
                if(TEST==8 && pc==12) begin pending[p].fault=1; pending[p].due=branch_due; end
                if(TEST==3 && pc==12) begin pending[p].fault=1; pending[p].due=cycle+2; end
                if(TEST==4 && pc==0) pending[p].due=cycle+100;
                if(TEST==5 && pc==4) pending[p].nonspec=1;
                if(TEST==7 && pc==4) pending[p].due=cycle+25;
                if(TEST==11 && pc==4) begin pending[p].due=cycle+65; pending[p].next_pc=128; pending[p].data=8; end
                if(TEST==11 && pc==12) begin pending[p].due=cycle+8; pending[p].next_pc=160; pending[p].data=16; end
                if(TEST==11 && pc==16) pending[p].due=cycle+80;
                if(TEST==16 && pc==4) begin pending[p].due=cycle+20; pending[p].next_pc=128; end
                if(TEST==17 && pc==4) pending[p].fault=1;
                if(TEST==18 && pc==4) pending[p].fault=1;
                if(TEST==12 && pc==0) begin pending[p].fault=1; pending[p].due=cycle+8; end
            end
        end
    end
    task automatic tick(input int n=1); repeat(n) @(negedge clk); endtask
    task automatic send(input int pc,rd,rs1,imm,input bit control=0,mem=0,store=0,csr=0,finish=0,input int rs2=0);
        i_decode_valid=1; i_decode_pc=pc; i_decode_epoch=o_fetch_epoch;
        i_decode_rd=AW'(rd); i_decode_rs1=AW'(rs1); i_decode_rs2=AW'(rs2);
        i_decode_write=rd!=0; i_decode_imm=imm; i_decode_control=control; i_decode_memory=mem;
        i_decode_store=store; i_decode_csr=csr; i_decode_end=finish;
        i_decode_path=mem ? 2 : csr ? 1 : 0;
        #1;
        while(!o_decode_ready) begin
            tick();
            if(o_redirect && o_redirect_pc!=PC_W'(pc)) begin i_decode_valid=0; return; end
            i_decode_epoch=o_fetch_epoch; #1;
        end
        @(posedge clk); #1;
        last_phy[rd]=dut.U_FCL.new_phy;
        @(negedge clk);
        i_decode_valid=0;
    endtask
    task automatic drain;
        i_decode_valid=0;
        tick(5);
        while(!dut.U_FCL.all_empty || dut.U_FCL.state!=1 || !dut.i_mem_confirmed_empty || bus_pending) tick();
        tick(5);
    endtask
    task automatic check_reg(input int arch,input logic [31:0] expected);
        assert(prf[dut.U_FCL.U_NEL.map[arch]]==expected)
            else $fatal(1,"x%0d expected %h got %h",arch,expected,prf[dut.U_FCL.U_NEL.map[arch]]);
    endtask
    initial begin
        TEST=0;
        if($value$plusargs("TEST=%d",TEST)) begin end
        clk='0;
        reset_n='0;
        i_reset_pc='0;
        i_decode_valid='0;
        i_decode_epoch='0;
        i_decode_pc='0;
        i_decode_path='0;
        i_decode_uop='0;
        i_decode_imm='0;
        i_decode_rd='0;
        i_decode_rs1='0;
        i_decode_rs2='0;
        i_decode_write='0;
        i_decode_control='0;
        i_decode_memory='0;
        i_decode_store='0;
        i_decode_csr='0;
        i_decode_end='0;
        i_decode_fault='0;
        i_decode_cause='0;
        i_decode_tval='0;
        i_ex_ready='0;
        i_result_valid='0;
        i_result_fault='0;
        i_result_token='0;
        i_result_data='0;
        i_result_next='0;
        i_result_tval='0;
        i_result_cause='0;
        i_cancel_valid='0;
        i_cancel_token='0;
        i_agu_valid='0;
        i_agu_token='0;
        i_interrupt='0;
        i_interrupt_cause='0;
        i_trap_vector='0;
        i_agu_address='0; i_agu_tval='0;
        i_agu_data='0;
        i_agu_mask='0;
        i_agu_nonspec='0;
        i_agu_fault='0;
        i_agu_cause='0;
        i_mem_ready='0;
        i_mem_response_valid='0;
        i_mem_response_data='0;
        i_mem_response_fault='0;
        i_mem_response_cause='0;
        i_system_error_ready='0;
        i_ex_ready='1; i_trap_vector=256; i_interrupt_cause=11;
        tick(3); reset_n=1; tick(3);
        case(TEST)
        0: begin
            send(0,1,0,10); send(4,2,1,7); send(8,1,2,5); send(12,0,1,1,0,0,0,0,1);
            drain(); check_reg(1,22); check_reg(2,17); assert(traps==0);
        end
        1,3,8,14,15: begin
            send(0,1,0,10); send(4,2,1,1); send(8,3,0,0,1);
            send(12,1,0,99); send(16,0,0,64,0,1,1,0,0,1); send(20,4,0,80,0,1,0,0,1);
            drain(); assert(traps==0) else $fatal(1,"wrong path fault trapped");
            assert(o_fetch_pc==128); assert(stores==0); check_reg(1,10); check_reg(3,12);
            send(128,5,1,2,0,0,0,0,1); drain(); check_reg(5,12);
        end
        2: begin
            send(0,1,0,42); send(4,0,0,64,0,1,1,0,0,1);
            send(8,2,0,77); send(12,1,0,99,0,0,0,0,1);
            drain(); assert(traps==1 && trap_pc_seen==8 && !trap_irq_seen);
            check_reg(1,42); check_reg(2,0); assert(stores==1 && memory[16]==42);
        end
        4: begin
            send(0,1,0,10); send(4,2,0,20,0,0,0,0,1);
            tick(15); i_interrupt=1; tick(); i_interrupt=0; drain();
            assert(traps==1 && trap_irq_seen && trap_pc_seen==0); check_reg(1,0); check_reg(2,0);
        end
        5: begin
            send(0,0,0,64,0,1,1); send(4,1,0,80,0,1,0,0,1);
            drain(); assert(traps==0 && stores==1); check_reg(1,32'h11110014);
        end
        6: begin
            send(0,1,0,42); send(4,0,0,64,0,1,1,0,1,1);
            tick(60); assert(confirms>0 && stores==1 && error_count==0);
            send(8,2,1,1,0,0,0,0,1); drain();
            assert(error_count==1 && traps==0); check_reg(2,43);
        end
        7: begin
            send(0,1,0,4); send(4,2,1,8,0,0,0,1); send(8,3,2,1,0,0,0,0,1);
            drain(); check_reg(1,4); check_reg(2,12); check_reg(3,13); assert(traps==0);
        end
        9: begin
            send(0,1,0,42); send(4,0,0,64,0,1,1,0,0,1); send(8,2,0,64,0,1,0,0,1);
            drain(); check_reg(2,42); assert(stores==1);
        end
        10: begin
            for(int n=0;n<40;n++) send(n*4,1,1,1,0,0,0,0,n%4==3);
            drain(); check_reg(1,40);
        end
        11: begin
            send(0,1,0,10); send(4,3,0,0,1); send(8,1,0,99); send(12,4,0,0,1); send(16,5,0,3,0,0,0,0,1);
            drain(); assert(o_fetch_pc==128 && traps==0); check_reg(1,10); check_reg(3,8); check_reg(4,0); check_reg(5,0);
            send(128,6,1,2,0,0,0,0,1); drain(); check_reg(6,12);
        end
        12: begin
            send(0,1,0,9); send(4,2,0,8,0,0,0,0,1); drain();
            assert(traps==1 && trap_pc_seen==0); check_reg(1,0); check_reg(2,0);
            send(256,3,0,7,0,0,0,0,1); drain(); check_reg(3,7);
        end
        13: begin
            i_decode_fault=1; i_decode_cause=2; i_decode_tval=32'hfeed;
            send(0,1,0,9,0,0,0,0,1); i_decode_fault=0; drain();
            assert(traps==1 && trap_pc_seen==0 && o_trap_tval==32'hfeed); check_reg(1,0);
            assert(issued_count[0]==0);
            send(256,3,0,7,0,0,0,0,1); drain(); check_reg(3,7);
        end
        16: begin
            send(0,0,0,64,0,1,1,0,1); send(4,0,0,0,1);
            send(8,0,0,80,0,1,1,0,1); drain();
            assert(traps==0 && stores==1 && o_fetch_pc==128 && memory[16]==0 && memory[20]==32'h11110014);
        end
        17: begin
            send(0,1,0,42,0,0,0,0,1); send(4,2,0,9,0,0,0,1);
            send(8,3,0,99,0,0,0,0,1); drain();
            assert(traps==1 && trap_pc_seen==4); check_reg(1,42); check_reg(2,0); check_reg(3,0);
        end
        18: begin
            send(0,1,0,42); send(4,0,0,64,0,1,1,0,0,1); send(8,2,0,9,0,0,0,0,1); drain();
            assert(traps==1 && trap_pc_seen==4 && o_trap_cause==7 && o_trap_tval==32'h10040 && stores==0);
            check_reg(1,42); check_reg(2,0);
        end
        default: $fatal(1,"Unknown test");
        endcase
        $display("PASS gen3 TEST=%0d windows=%0d size=%0d PHY=%0d",TEST,WINDOWS,WINDOW_SIZE,PHY); $finish;
    end
    initial begin #200000; $fatal(1,"timeout TEST=%0d cycle=%0d state=%0d head=%0d tail=%0d fetch=%h",TEST,cycle,dut.U_FCL.state,dut.U_FCL.head,dut.U_FCL.tail,o_fetch_pc); end
endmodule
