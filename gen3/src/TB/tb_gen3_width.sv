`timescale 1ns/1ps
module tb_gen3_width;
    parameter int DECODE=3, DISPATCH=DECODE, RETURNS=DECODE, EX_LANES=6, EX_RESULTS=EX_LANES,
        AGU_LANES=2, MEM_RESULTS=2, MEM_OUTSTANDING=4, MEM_EX_LANES=2,
        WINDOWS=4, WINDOW_SIZE=8, PHY=48, LSQ_DEPTH=24, ENTRIES=32, ISSUE=EX_LANES, UPDATES=EX_LANES;
    parameter bit MEM_TAGGED_RESPONSES=0;
    localparam int PC_W=32,DATA_W=32,IMM_W=32,UOP_W=5,ARCH=16,PATHS=3,GEN_W=8,EPOCH_W=8;
    localparam int SLOTS=WINDOWS*WINDOW_SIZE,SW=(SLOTS>1)?$clog2(SLOTS):1,TW=SW+GEN_W,FW=(WINDOWS>1)?$clog2(WINDOWS):1,AW=$clog2(ARCH),PW=$clog2(PHY),XW=2;
    localparam int EX_W=PC_W+TW+FW+XW+UOP_W+IMM_W+3*PW,RESULTS=EX_RESULTS+MEM_RESULTS;
    localparam int MEM_ID_W=(MEM_OUTSTANDING>1)?$clog2(MEM_OUTSTANDING):1;
    localparam int PATH_LANES[PATHS]='{1,EX_LANES-1-MEM_EX_LANES,MEM_EX_LANES};
    logic  clk;
    logic  reset_n;
    logic [PC_W-1:0] i_reset_pc;
    logic [PC_W-1:0] o_fetch_pc;
    logic [EPOCH_W-1:0] o_fetch_epoch;
    logic [DECODE-1:0] i_decode_valid;
    logic [DECODE-1:0] o_decode_ready;
    logic [EPOCH_W-1:0] i_decode_epoch;
    logic [DECODE*(PC_W)-1:0] i_decode_pc;
    logic [DECODE*(XW)-1:0] i_decode_path;
    logic [DECODE*(UOP_W)-1:0] i_decode_uop;
    logic [DECODE*(IMM_W)-1:0] i_decode_imm;
    logic [DECODE*(AW)-1:0] i_decode_rd;
    logic [DECODE*(AW)-1:0] i_decode_rs1;
    logic [DECODE*(AW)-1:0] i_decode_rs2;
    logic [DECODE-1:0] i_decode_write;
    logic [DECODE-1:0] i_decode_control;
    logic [DECODE-1:0] i_decode_memory;
    logic [DECODE-1:0] i_decode_store;
    logic [DECODE-1:0] i_decode_csr;
    logic [DECODE-1:0] i_decode_end;
    logic [DECODE-1:0] i_decode_fault;
    logic [DECODE*5-1:0] i_decode_cause;
    logic [DECODE*(PC_W)-1:0] i_decode_tval;
    logic [EX_LANES-1:0] o_ex_valid;
    logic [EX_LANES-1:0] i_ex_ready;
    logic [EX_LANES*EX_W-1:0] o_ex_data;
    logic [EX_LANES*TW-1:0] o_ex_token;
    logic [EX_LANES-1:0] o_ex_memory;
    logic [EX_LANES-1:0] o_ex_store;
    logic [EX_LANES-1:0] o_ex_csr;
    logic [EX_RESULTS-1:0] i_result_valid;
    logic [EX_RESULTS-1:0] i_result_fault;
    logic [EX_RESULTS*TW-1:0] i_result_token;
    logic [EX_RESULTS*DATA_W-1:0] i_result_data;
    logic [EX_RESULTS*PC_W-1:0] i_result_next;
    logic [EX_RESULTS*PC_W-1:0] i_result_tval;
    logic [EX_RESULTS*5-1:0] i_result_cause;
    logic [EX_RESULTS-1:0] o_result_ready;
    logic [EX_LANES-1:0] i_cancel_valid;
    logic [EX_LANES*TW-1:0] i_cancel_token;
    logic [RESULTS-1:0] o_wb_valid;
    logic [RESULTS*PW-1:0] o_wb_phy;
    logic [RESULTS*DATA_W-1:0] o_wb_data;
    logic [RESULTS*UOP_W-1:0] o_wb_uop;
    logic [SLOTS-1:0] o_kill;
    logic [AGU_LANES-1:0] i_agu_valid;
    logic [AGU_LANES*(TW)-1:0] i_agu_token;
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
    logic [AGU_LANES-1:0] o_agu_ready;
    logic [AGU_LANES*(PC_W)-1:0] i_agu_address;
    logic [AGU_LANES*(PC_W)-1:0] i_agu_tval;
    logic [AGU_LANES*(DATA_W)-1:0] i_agu_data;
    logic [AGU_LANES*(DATA_W/8)-1:0] i_agu_mask;
    logic [AGU_LANES-1:0] i_agu_nonspec;
    logic [AGU_LANES-1:0] i_agu_fault;
    logic [AGU_LANES*5-1:0] i_agu_cause;
    logic  o_mem_valid;
    logic  o_mem_store;
    logic  i_mem_ready;
    logic [PC_W-1:0] o_mem_address;
    logic [DATA_W-1:0] o_mem_data;
    logic [DATA_W/8-1:0] o_mem_mask;
    logic [MEM_ID_W-1:0] o_mem_id;
    logic [MEM_ID_W-1:0] i_mem_response_id;
    logic  i_mem_response_valid;
    logic  o_mem_response_ready;
    logic [DATA_W-1:0] i_mem_response_data;
    logic  i_mem_response_fault;
    logic [4:0] i_mem_response_cause;
    logic  o_system_error_valid;
    logic  i_system_error_ready;
    logic [PC_W-1:0] o_system_error_address;
    logic [4:0] o_system_error_cause;
    oryukdo_gen3_scheduler #(.DECODE(DECODE),.DISPATCH(DISPATCH),.RETURNS(RETURNS),.ARCH(ARCH),.PHY(PHY),
        .WINDOWS(WINDOWS),.WINDOW_SIZE(WINDOW_SIZE),.EX_LANES(EX_LANES),.EX_RESULTS(EX_RESULTS),.PATH_LANES(PATH_LANES),
        .AGU_LANES(AGU_LANES),.MEM_RESULTS(MEM_RESULTS),.MEM_OUTSTANDING(MEM_OUTSTANDING),.MEM_TAGGED_RESPONSES(MEM_TAGGED_RESPONSES),
        .GEN_W(GEN_W),.EPOCH_W(EPOCH_W),.ENTRIES(ENTRIES),.ISSUE(ISSUE),.UPDATES(UPDATES),.RS_DEPTH(16),.LSQ_DEPTH(LSQ_DEPTH)) dut (.*);
    typedef struct packed {
        logic valid, control, mem, store, csr, finish, fault, nonspec;
        integer rd,rs1,rs2,imm;
    } instruction_t;
    instruction_t program_mem[256];
    typedef struct packed {
        logic valid, mem, store, fault, nonspec;
        logic [TW-1:0] token;
        logic [31:0] pc,data,next_pc,address;
        integer due;
    } pending_t;
    pending_t pending[256];
    typedef struct packed {
        logic valid;
        logic [MEM_ID_W-1:0] id;
        logic [31:0] data;
        integer due,sequence_number;
    } bus_t;
    bus_t bus[128];
    logic [31:0] prf[PHY], memory[256], golden_memory[256], golden_regs[ARCH];
    integer cycle, TEST, traps, expected_traps, expected_trap_pc, observed_trap_pc, request_sequence;
    integer decode_peak,dispatch_peak,ex_peak,agu_peak,complete_peak,bus_peak,full_decode_cycles,total_decode;
    logic [TW-1:0] issued_tokens[256];
    integer issued_total, simultaneous_faults, restart_faults, wrapped_events;
    integer selected_result[EX_RESULTS],selected_agu[AGU_LANES],selected_response,issued[256];
    always #5 clk=~clk;
    task automatic tick(input int n=1); repeat(n) @(negedge clk); endtask
    task automatic instruction(input int pc,rd,rs1,imm,input bit mem=0,store=0,control=0,csr=0,fault=0,input int rs2=0);
        program_mem[pc/4]='{valid:1'b1,rd:rd,rs1:rs1,rs2:rs2,imm:imm,mem:mem,store:store,control:control,csr:csr,
            fault:fault,finish:1'b0,nonspec:1'b0};
    endtask
    task automatic reference_model;
        integer pc;
        logic [31:0] result_value;
        pc=0; expected_traps=0; expected_trap_pc=0;
        for(int a=0;a<ARCH;a++) golden_regs[a]=0;
        for(int a=0;a<256;a++) golden_memory[a]=32'h100000+32'(a);
        while(program_mem[pc/4].valid) begin
            if(program_mem[pc/4].fault) begin expected_traps=1; expected_trap_pc=pc; return; end
            if(program_mem[pc/4].store) golden_memory[program_mem[pc/4].imm/4]=golden_regs[program_mem[pc/4].rs2];
            if(program_mem[pc/4].control) result_value=32'(pc+4);
            else if(program_mem[pc/4].mem) result_value=golden_memory[program_mem[pc/4].imm/4];
            else result_value=golden_regs[program_mem[pc/4].rs1]+32'(program_mem[pc/4].imm);
            if(program_mem[pc/4].rd!=0) golden_regs[program_mem[pc/4].rd]=result_value;
            pc=program_mem[pc/4].control ? 128 : pc+4;
        end
    endtask
    always @(negedge clk) begin
        i_decode_valid='0; i_result_valid='0; i_agu_valid='0; i_mem_response_valid=0;
        i_ex_ready='1; i_mem_ready=reset_n && cycle%5!=0; i_system_error_ready=1;
        for(int r=0;r<EX_RESULTS;r++) selected_result[r]=-1;
        for(int a=0;a<AGU_LANES;a++) selected_agu[a]=-1;
        if(reset_n) begin
            i_decode_epoch=o_fetch_epoch;
            for(int l=0;l<DECODE;l++) begin
                automatic int pc=int'(o_fetch_pc)+4*l;
                if(pc<1024) begin
                    i_decode_valid[l]=program_mem[pc/4].valid; i_decode_pc[l*32+:32]=32'(pc);
                    i_decode_rd[l*AW+:AW]=AW'(program_mem[pc/4].rd);
                    i_decode_rs1[l*AW+:AW]=AW'(program_mem[pc/4].rs1); i_decode_rs2[l*AW+:AW]=AW'(program_mem[pc/4].rs2);
                    i_decode_write[l]=program_mem[pc/4].rd!=0; i_decode_imm[l*32+:32]=32'(program_mem[pc/4].imm);
                    i_decode_control[l]=program_mem[pc/4].control; i_decode_memory[l]=program_mem[pc/4].mem;
                    i_decode_fault[l]=(TEST==9 && pc==4); i_decode_cause[l*5+:5]=2; i_decode_tval[l*32+:32]=32'hfeed;
                    i_decode_store[l]=program_mem[pc/4].store; i_decode_csr[l]=program_mem[pc/4].csr; i_decode_end[l]=program_mem[pc/4].finish;
                    i_decode_path[l*XW+:XW]=program_mem[pc/4].mem ? XW'(2) : program_mem[pc/4].control ? XW'(0) : XW'(1);
                end
            end
            for(int scan=0;scan<256;scan++) begin
                // Reverse result-port order: port number must not decide age.
                automatic int p=(TEST==10 || TEST==12) ? 255-scan : scan;
                if(pending[p].valid && pending[p].due<=cycle &&
                    !(TEST==11 && pending[p].pc==0 && dut.U_FCL.state!=5)) begin
                    if(pending[p].mem) begin
                        for(int a=0;a<AGU_LANES;a++) if(selected_agu[a]<0) begin
                            selected_agu[a]=p; i_agu_valid[a]=1; i_agu_token[a*TW+:TW]=pending[p].token;
                            i_agu_address[a*32+:32]=pending[p].address; i_agu_tval[a*32+:32]=pending[p].address;
                            i_agu_data[a*32+:32]=pending[p].data; i_agu_mask[a*4+:4]=4'b1111;
                            i_agu_fault[a]=pending[p].fault; i_agu_nonspec[a]=pending[p].nonspec; i_agu_cause[a*5+:5]=7;
                            break;
                        end
                    end else begin
                        for(int r=0;r<EX_RESULTS;r++) if(selected_result[r]<0) begin
                            selected_result[r]=p; i_result_valid[r]=1; i_result_token[r*TW+:TW]=pending[p].token;
                            i_result_data[r*32+:32]=pending[p].data; i_result_next[r*32+:32]=pending[p].next_pc;
                            i_result_fault[r]=pending[p].fault; i_result_cause[r*5+:5]=(TEST==10 && pending[p].pc==4) ? 5 : 2;
                            i_result_tval[r*32+:32]=32'hbad+((TEST==10)?pending[p].pc:0);
                            break;
                        end
                    end
                end
            end
            if(selected_response<0) begin
                for(int b=0;b<128;b++) if(bus[b].valid &&
                    (selected_response<0 || (MEM_TAGGED_RESPONSES ? bus[b].sequence_number>bus[selected_response].sequence_number :
                        bus[b].sequence_number<bus[selected_response].sequence_number))) begin
                    if(!MEM_TAGGED_RESPONSES || bus[b].due<=cycle) selected_response=b;
                end
            end
            if(selected_response>=0 && bus[selected_response].due<=cycle) begin
                i_mem_response_valid=1; i_mem_response_id=bus[selected_response].id; i_mem_response_data=bus[selected_response].data;
                i_mem_response_fault=0; i_mem_response_cause=0;
            end else if(MEM_TAGGED_RESPONSES) selected_response=-1;
        end
    end
    always @(posedge clk) begin
        if(!reset_n) begin
            cycle=0; issued_total=0; simultaneous_faults=0; restart_faults=0; wrapped_events=0; traps=0; observed_trap_pc=0; request_sequence=0; selected_response=-1;
            decode_peak=0; dispatch_peak=0; ex_peak=0; agu_peak=0; complete_peak=0; bus_peak=0; full_decode_cycles=0; total_decode=0;
            for(int p=0;p<PHY;p++) prf[p]=0;
            for(int p=0;p<256;p++) begin pending[p]='0; memory[p]=32'h100000+32'(p); issued[p]=0; end
            for(int b=0;b<128;b++) bus[b]='0;
        end else begin
            automatic int decoded=$countones(i_decode_valid & o_decode_ready);
            automatic int dispatched=$countones(dut.o_dispatch_valid & dut.i_dispatch_ready);
            automatic int agus=$countones(i_agu_valid & o_agu_ready);
            automatic int completed=$countones(dut.memory_done_valid);
            automatic int bus_count=0;
            cycle++; total_decode+=decoded;
            if(TEST==10 && $countones(i_result_valid & i_result_fault)>=2) begin
                simultaneous_faults++;
                assert(dut.U_FCL.event_valid && dut.U_FCL.ins[dut.U_FCL.event_slot].pc==0)
                    else $fatal(1,"younger result lane won simultaneous faults");
            end
            if(TEST==11 && dut.U_FCL.state==5 && |(i_result_valid & i_result_fault)) restart_faults++;
            if(TEST==12 && WINDOWS>1 && $countones(i_result_valid)>=2) begin
                automatic int first=(WINDOWS-1)*4;
                automatic bit older_seen=0, younger_seen=0;
                for(int r=0;r<EX_RESULTS;r++) if(i_result_valid[r]) begin
                    automatic int slot=int'(i_result_token[r*TW+:SW]);
                    if(dut.U_FCL.ins[slot].pc==first) begin
                        older_seen=1; assert(slot/WINDOW_SIZE==WINDOWS-1) else $fatal(1,"wrap precondition older");
                    end
                    if(dut.U_FCL.ins[slot].pc==first+4) begin
                        younger_seen=1; assert(slot/WINDOW_SIZE==0) else $fatal(1,"wrap precondition younger");
                    end
                end
                if(older_seen && younger_seen) begin
                    wrapped_events++;
                    assert(dut.U_FCL.event_valid && !dut.U_FCL.event_fault && dut.U_FCL.ins[dut.U_FCL.event_slot].pc==first)
                        else $fatal(1,"numeric FDU order overrode ring age");
                end
            end
            if(decoded>decode_peak) decode_peak=decoded;
            if(decoded==DECODE) full_decode_cycles++;
            if(dispatched>dispatch_peak) dispatch_peak=dispatched;
            if($countones(o_ex_valid & i_ex_ready)>ex_peak) ex_peak=$countones(o_ex_valid & i_ex_ready);
            if(agus>agu_peak) agu_peak=agus;
            if(completed>complete_peak) complete_peak=completed;
            if(o_trap) begin
                traps++; observed_trap_pc=int'(o_trap_pc);
                if(TEST==10) assert(o_trap_cause==2 && o_trap_tval==32'hbad)
                    else $fatal(1,"younger fault metadata selected");
            end
            for(int r=0;r<RESULTS;r++) if(o_wb_valid[r]) prf[o_wb_phy[r*PW+:PW]]=o_wb_data[r*32+:32];
            for(int r=0;r<EX_RESULTS;r++) if(i_result_valid[r] && o_result_ready[r]) pending[selected_result[r]].valid=0;
            for(int a=0;a<AGU_LANES;a++) if(i_agu_valid[a] && o_agu_ready[a]) pending[selected_agu[a]].valid=0;
            if(i_mem_response_valid && o_mem_response_ready) begin bus[selected_response].valid=0; selected_response=-1; end
            if(o_mem_valid && i_mem_ready) begin
                automatic int p=-1;
                for(int b=0;b<128;b++) if(p<0 && !bus[b].valid) p=b;
                assert(p>=0);
                if(o_mem_store) for(int b=0;b<4;b++) if(o_mem_mask[b]) memory[o_mem_address/4][8*b+:8]=o_mem_data[8*b+:8];
                bus[p]='{valid:1'b1,id:o_mem_id,data:memory[o_mem_address/4],due:cycle+30+((request_sequence%4)==0?25:0),sequence_number:request_sequence};
                request_sequence++;
            end
            for(int b=0;b<128;b++) if(bus[b].valid) bus_count++;
            if(bus_count>bus_peak) bus_peak=bus_count;
            assert(bus_count<=MEM_OUTSTANDING);
            for(int r=0;r<EX_LANES;r++) if(o_ex_valid[r] && i_ex_ready[r]) begin
                automatic int p=-1;
                automatic logic [EX_W-1:0] packet=o_ex_data[r*EX_W+:EX_W];
                automatic int pc=int'(packet[0+:32]);
                automatic int src1=int'(packet[EX_W-2*PW+:PW]);
                automatic int src2=int'(packet[EX_W-PW+:PW]);
                automatic logic [31:0] imm=packet[PC_W+TW+FW+XW+UOP_W+:IMM_W];
                for(int k=0;k<256;k++) if(p<0 && !pending[k].valid) p=k;
                assert(p>=0 && pc<1024);
                issued[pc/4]++;
                for(int n=0;n<issued_total;n++) assert(issued_tokens[n]!=o_ex_token[r*TW+:TW])
                    else $fatal(1,"duplicate issue token=%h PC=%0d",o_ex_token[r*TW+:TW],pc);
                issued_tokens[issued_total]=o_ex_token[r*TW+:TW]; issued_total++;
                pending[p]='{valid:1'b1,mem:o_ex_memory[r],store:o_ex_store[r],fault:program_mem[pc/4].fault,nonspec:program_mem[pc/4].nonspec,
                    token:o_ex_token[r*TW+:TW],pc:32'(pc),data:prf[src1]+imm,next_pc:32'(pc+4),address:imm,due:cycle+3};
                if(o_ex_memory[r]) begin pending[p].data=prf[src2]; pending[p].due=cycle+8; end
                if(program_mem[pc/4].control) begin pending[p].next_pc=128; pending[p].data=32'(pc+4); pending[p].due=cycle+50; end
                if(TEST==7 && pc==0) pending[p].due=cycle+80;
                if(TEST==7 && pc==8) pending[p].due=cycle+15;
                if(TEST==2 && pc==12) pending[p].due=cycle+30;
                if(TEST==10 && (pc==0 || pc==4)) pending[p].due=200;
                if(TEST==11 && pc==0) pending[p].due=0;
                if(TEST==11 && pc==4) pending[p].due=cycle+15;
                if(TEST==12 && (pc==(WINDOWS-1)*4 || pc==WINDOWS*4)) pending[p].due=200;
            end
        end
    end
    initial begin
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
        i_agu_address='0;
        i_agu_tval='0;
        i_agu_data='0;
        i_agu_mask='0;
        i_agu_nonspec='0;
        i_agu_fault='0;
        i_agu_cause='0;
        i_mem_ready='0;
        i_mem_response_id='0;
        i_mem_response_valid='0;
        i_mem_response_data='0;
        i_mem_response_fault='0;
        i_mem_response_cause='0;
        i_system_error_ready='0;
        TEST=0; if($value$plusargs("TEST=%d",TEST)) begin end
        i_trap_vector=512;
        for(int p=0;p<256;p++) program_mem[p]='0;
        case(TEST)
        0: begin
            // Multi-writer RAW/WAW within bundles, followed by independent
            // streams which must actually exercise parallel admission/issue.
            for(int n=0;n<12;n++) instruction(n*4,1,1,1);
            for(int n=12;n<48;n++) instruction(n*4,1+n%12,0,n+7);
        end
        1: begin
            instruction(0,1,0,42); instruction(4,2,1,1); instruction(8,3,0,0,0,0,1);
            instruction(12,1,0,99); instruction(16,0,0,64,1,1,0,0,0,1);
            instruction(20,4,0,7,0,0,0,0,1);
            for(int n=0;n<12;n++) instruction(128+n*4,5,5,1);
        end
        2: begin
            instruction(0,1,0,42); instruction(4,0,0,64,1,1,0,0,0,1);
            instruction(8,2,1,5); instruction(12,3,0,99,0,0,0,0,1);
            for(int n=4;n<12;n++) instruction(n*4,2,0,99);
        end
        3: begin
            // Independent memory inputs: the bus must hold multiple reads
            // outstanding before any response, including reverse ID returns.
            for(int n=0;n<12;n++) instruction(n*4,n+1,0,64+n*4,1);
        end
        4: begin
            for(int n=0;n<4;n++) instruction(n*4,n+1,0,30+n);
            for(int n=4;n<12;n++) instruction(n*4,0,0,64+(n-4)*4,1,1,0,0,0,1+n%4);
            for(int n=12;n<20;n++) instruction(n*4,5+(n-12)%8,0,64+(n-12)*4,1);
        end
        5: begin
            instruction(0,1,0,42); instruction(4,0,0,64,1,1,0,0,0,1);
            instruction(8,2,1,3,0,0,0,1); instruction(12,3,2,5);
            instruction(16,4,0,64,1); program_mem[4].nonspec=1;
            instruction(20,5,4,1);
        end
        6: begin
            instruction(0,14,0,0,0,0,1);
            for(int n=1;n<13;n++) instruction(n*4,n,0,64+n*4,1);
            instruction(128,1,0,77); instruction(132,2,1,1);
        end
        7: begin
            instruction(0,14,0,0,0,0,1); instruction(4,1,0,99); instruction(8,15,0,0,0,0,1);
            for(int n=3;n<12;n++) instruction(n*4,1,1,1);
            instruction(128,1,0,77); instruction(132,2,1,1);
        end
        8: begin
            instruction(0,1,0,42); instruction(4,1,1,5,0,0,0,0,1);
            for(int n=2;n<12;n++) instruction(n*4,1,1,1);
        end
        9: begin
            instruction(0,1,0,42); instruction(4,1,1,5,0,0,0,0,1);
            for(int n=2;n<12;n++) instruction(n*4,1,1,1);
        end
        10: begin
            // Two runtime faults, with the younger result on the lower port.
            instruction(0,1,0,99,0,0,0,0,1); instruction(4,2,0,99,0,0,0,0,1);
            instruction(8,3,0,99);
        end
        11: begin
            // An older EX fault arrives exactly during RESTART after a younger
            // branch redirect. The per-FDU pending record must retain it.
            instruction(0,1,0,99,0,0,0,0,1);
            // With one FDU, waiting for the registered branch prediction may
            // close its prefix before the branch can enter. A younger runtime
            // fault in the same admission bundle triggers recovery instead.
            if(WINDOWS==1) instruction(4,2,0,99,0,0,0,0,1);
            else instruction(4,2,0,0,0,0,1);
            instruction(8,3,0,99); instruction(128,4,0,99);
        end
        12: begin
            // Advance the ring to put the older branch in the highest FDU,
            // then return its misprediction with a younger fault in FDU zero.
            for(int n=0;n<WINDOWS-1;n++) begin instruction(n*4,1,0,n); program_mem[n].finish=1; end
            instruction((WINDOWS-1)*4,2,0,0,0,0,1);
            instruction(WINDOWS*4,3,0,99,0,0,0,0,1);
            instruction(128,4,0,77);
        end
        default: $fatal(1,"bad test");
        endcase
        reference_model();
        tick(3); reset_n=1; tick(10);
        while(!dut.U_FCL.all_empty || dut.U_FCL.state!=1 || !dut.i_mem_confirmed_empty ||
            (int'(o_fetch_pc)<1024 && program_mem[o_fetch_pc/4].valid)) tick();
        tick(10);
        assert(traps==expected_traps && (traps==0 || observed_trap_pc==expected_trap_pc))
            else $fatal(1,"trap count/PC mismatch got %0d/%0d expected %0d/%0d",traps,observed_trap_pc,expected_traps,expected_trap_pc);
        if(TEST==10) assert(simultaneous_faults==1) else $fatal(1,"simultaneous fault coverage missing");
        if(TEST==11) assert(restart_faults==1) else $fatal(1,"RESTART fault coverage missing");
        if(TEST==12 && WINDOWS>1) assert(wrapped_events==1) else $fatal(1,"ring-wrap event coverage missing");
        if(TEST==9) assert(issued[1]==0) else $fatal(1,"decode fault issued");
        for(int a=0;a<ARCH;a++) assert(prf[dut.U_FCL.U_NEL.map[a]]==golden_regs[a])
            else $fatal(1,"x%0d got %h expected %h",a,prf[dut.U_FCL.U_NEL.map[a]],golden_regs[a]);
        for(int a=0;a<256;a++) assert(memory[a]==golden_memory[a]) else $fatal(1,"memory %0d mismatch",a);
        if(TEST==0 && PHY>DECODE && SLOTS>=DECODE) begin
            assert(decode_peak==DECODE) else $fatal(1,"decode path silently serialized: %0d",decode_peak);
            assert(dispatch_peak==DISPATCH) else $fatal(1,"dispatch path silently serialized: %0d",dispatch_peak);
            assert(full_decode_cycles>=2) else $fatal(1,"no repeated wide admission");
        end
        if(TEST==0 && PHY>=32 && WINDOW_SIZE>=8) assert(ex_peak>=((DISPATCH<PATH_LANES[1])?DISPATCH:PATH_LANES[1]))
            else $fatal(1,"EX issue path silently serialized: %0d",ex_peak);
        if(TEST==3 && LSQ_DEPTH>=MEM_OUTSTANDING && PHY>=MEM_OUTSTANDING+1 && SLOTS>=MEM_OUTSTANDING)
            assert(bus_peak==MEM_OUTSTANDING) else $fatal(1,"outstanding capacity not reached: %0d",bus_peak);
        if(TEST==4 && DECODE>=2 && MEM_EX_LANES>=2 && AGU_LANES>=2 && MEM_RESULTS>=2 && PHY>=24 && WINDOW_SIZE>=8) begin
            assert(agu_peak>=2) else $fatal(1,"AGU path serialized");
            assert(complete_peak>=2) else $fatal(1,"memory completion path serialized");
        end
        $display("PASS gen3 width TEST=%0d DECODE=%0d DISPATCH=%0d EX=%0d peaks decode=%0d dispatch=%0d ex_issue=%0d agu=%0d completion=%0d outstanding=%0d full_cycles=%0d",TEST,DECODE,DISPATCH,EX_LANES,decode_peak,dispatch_peak,ex_peak,agu_peak,complete_peak,bus_peak,full_decode_cycles);
        $finish;
    end
    initial begin #300000; $fatal(1,"wide timeout test=%0d state=%0d pc=%h head=%0d tail=%0d",TEST,dut.U_FCL.state,o_fetch_pc,dut.U_FCL.head,dut.U_FCL.tail); end
endmodule
