`timescale 1ns/1ps
// Independent serial reference with real allocation, completion, retirement
// and reverse undo. Exercises physical-ID reuse, not just combinational IDs.
module tb_gen3_rename;
    parameter int ARCH=16, PHY=64, LANES=4, RETURNS=3, RESULTS=3;
    localparam int AW=$clog2(ARCH), PW=$clog2(PHY), HISTORY=512;
    logic clk=0, reset_n=0;
    always #5 clk=~clk;
    logic [LANES*AW-1:0] i_rd, i_rs1, i_rs2;
    logic [LANES-1:0] i_valid, i_write, i_allocate;
    wire [LANES-1:0] o_available;
    wire [LANES*PW-1:0] o_new, o_old, o_rs1, o_rs2;
    wire [PHY-1:0] o_ready;
    logic [RESULTS-1:0] i_done;
    logic [RESULTS*PW-1:0] i_done_phy;
    logic i_undo;
    logic [AW-1:0] i_undo_arch;
    logic [PW-1:0] i_undo_old, i_undo_new;
    logic [RETURNS-1:0] i_free_old;
    logic [RETURNS*PW-1:0] i_old_phy;
    oryukdo_gen3_rename #(.ARCH(ARCH),.PHY(PHY),.LANES(LANES),.RETURNS(RETURNS),.RESULTS(RESULTS)) dut (.*);
    logic [PW-1:0] ref_map[ARCH], temp_map[ARCH];
    logic [PHY-1:0] ref_free, ref_ready, offered, allocated_before;
    logic [LANES-1:0] exp_available;
    logic [LANES*PW-1:0] exp_new, exp_old, exp_rs1, exp_rs2;
    typedef struct packed { logic [AW-1:0] arch; logic [PW-1:0] old_phy,new_phy; } history_t;
    history_t history[HISTORY];
    integer hhead=0, htail=0, hcount=0, retiring=0;
    integer cycles=0, peak=0, undos=0, returned=0, reused=0, shortages=0, raw=0, waw=0;
    logic [31:0] rng=32'h5a43f192;
    function automatic logic [31:0] random_word;
        rng^=rng<<13; rng^=rng>>17; rng^=rng<<5; return rng;
    endfunction
    task automatic idle;
        i_rd=0; i_rs1=0; i_rs2=0; i_valid=0; i_write=0; i_allocate=0;
        i_done=0; i_done_phy=0; i_undo=0; i_undo_arch=0; i_undo_old=0; i_undo_new=0;
        i_free_old=0; i_old_phy=0; retiring=0;
    endtask
    task automatic reference_comb;
        offered=ref_free; exp_new=0; exp_old=0; exp_rs1=0; exp_rs2=0; exp_available=0;
        for(int a=0;a<ARCH;a++) temp_map[a]=ref_map[a];
        for(int l=0;l<LANES;l++) begin
            exp_old[l*PW+:PW]=temp_map[i_rd[l*AW+:AW]];
            exp_rs1[l*PW+:PW]=temp_map[i_rs1[l*AW+:AW]];
            exp_rs2[l*PW+:PW]=temp_map[i_rs2[l*AW+:AW]];
            exp_available[l]=!i_valid[l] || !i_write[l] || i_rd[l*AW+:AW]==0;
            if(i_valid[l] && i_write[l] && i_rd[l*AW+:AW]!=0) begin
                for(int p=1;p<PHY;p++) if(offered[p] && !exp_available[l]) begin
                    exp_new[l*PW+:PW]=PW'(p); offered[p]=0; exp_available[l]=1;
                end
                if(exp_available[l]) temp_map[i_rd[l*AW+:AW]]=exp_new[l*PW+:PW];
            end
        end
    endtask
    task automatic accept_prefix(input int limit);
        automatic bit accepting=1;
        reference_comb();
        for(int l=0;l<LANES;l++) begin
            i_allocate[l]=accepting && l<limit && i_valid[l] && exp_available[l];
            if(!i_allocate[l]) accepting=0;
        end
    endtask
    task automatic retire_prefix(input int amount);
        retiring=(amount<hcount)?amount:hcount;
        for(int r=0;r<RETURNS;r++) if(r<retiring) begin
            i_free_old[r]=history[(hhead+r)%HISTORY].old_phy!=0;
            i_old_phy[r*PW+:PW]=history[(hhead+r)%HISTORY].old_phy;
        end
    endtask
    task automatic undo_latest;
        automatic int last=(htail+HISTORY-1)%HISTORY;
        assert(hcount>0);
        i_undo=1; i_undo_arch=history[last].arch;
        i_undo_old=history[last].old_phy; i_undo_new=history[last].new_phy;
    endtask
    task automatic step;
        automatic int allocated=0;
        #1; reference_comb();
        assert(o_available===exp_available && o_new===exp_new && o_old===exp_old && o_rs1===exp_rs1 && o_rs2===exp_rs2)
            else $fatal(1,"rename combinational mismatch cycle=%0d",cycles);
        assert(o_ready===ref_ready);
        for(int l=0;l<LANES;l++) begin
            if(i_valid[l] && i_write[l] && i_rd[l*AW+:AW]!=0 && !exp_available[l]) shortages++;
            for(int p=0;p<l;p++) if(i_valid[p] && i_write[p] && i_rd[p*AW+:AW]!=0 && exp_available[p]) begin
                if(i_rs1[l*AW+:AW]==i_rd[p*AW+:AW]) raw++;
                if(i_rd[l*AW+:AW]==i_rd[p*AW+:AW]) waw++;
            end
        end
        @(posedge clk);
        for(int r=0;r<RESULTS;r++) if(i_done[r]) ref_ready[i_done_phy[r*PW+:PW]]=1;
        for(int l=0;l<LANES;l++) if(i_allocate[l] && i_write[l] && i_rd[l*AW+:AW]!=0) begin
            automatic int p=int'(exp_new[l*PW+:PW]);
            assert(ref_free[p]);
            history[htail]='{arch:i_rd[l*AW+:AW],old_phy:exp_old[l*PW+:PW],new_phy:exp_new[l*PW+:PW]};
            htail=(htail+1)%HISTORY; hcount++; allocated++;
            if(allocated_before[p]) reused++;
            allocated_before[p]=1;
            ref_map[i_rd[l*AW+:AW]]=PW'(p); ref_free[p]=0; ref_ready[p]=0;
        end
        for(int r=0;r<RETURNS;r++) if(i_free_old[r] && i_old_phy[r*PW+:PW]!=0) begin
            assert(!ref_free[i_old_phy[r*PW+:PW]]);
            ref_free[i_old_phy[r*PW+:PW]]=1; returned++;
        end
        hhead=(hhead+retiring)%HISTORY; hcount-=retiring;
        if(i_undo) begin
            ref_map[i_undo_arch]=i_undo_old; ref_free[i_undo_new]=1; ref_ready[i_undo_new]=0;
            htail=(htail+HISTORY-1)%HISTORY; hcount--; undos++;
        end
        ref_free[0]=0; ref_ready[0]=1; ref_map[0]=0;
        assert(hcount>=0 && hcount<HISTORY);
        if(allocated>peak) peak=allocated;
        cycles++;
        #1;
        assert(o_ready===ref_ready && dut.free_phy===ref_free) else $fatal(1,"rename bitmap mismatch cycle=%0d",cycles);
        for(int a=0;a<ARCH;a++) assert(dut.map[a]===ref_map[a]) else $fatal(1,"rename map mismatch x%0d",a);
        @(negedge clk);
    endtask
    initial begin
        idle(); allocated_before=0;
        for(int a=0;a<ARCH;a++) ref_map[a]=0;
        ref_free='1; ref_free[0]=0; ref_ready='1;
        repeat(2) @(negedge clk); reset_n=1;
        // A full bundle repeatedly writes and reads the same architectural reg.
        // The PHY=5 / LANES=7 configuration must stop after four writers.
        i_valid='1; i_write='1;
        for(int l=0;l<LANES;l++) begin i_rd[l*AW+:AW]=AW'(1); i_rs1[l*AW+:AW]=AW'(1); i_rs2[l*AW+:AW]=AW'(1); end
        accept_prefix(LANES);
        // Allocation wins over a coincident completion's ready-bit update.
        i_done[0]=1; i_done_phy[0+:PW]=PW'(1); step();
        while(hcount>0) begin idle(); undo_latest(); step(); end
        // Fill every free PHY with a WAW chain, then verify exhaustion.
        while(|(ref_free >> 1)) begin
            idle(); i_valid='1; i_write='1;
            for(int l=0;l<LANES;l++) i_rd[l*AW+:AW]=AW'(1);
            accept_prefix(LANES); step();
        end
        idle(); i_valid='1; i_write='1;
        for(int l=0;l<LANES;l++) i_rd[l*AW+:AW]=AW'(1);
        accept_prefix(LANES); assert(i_allocate==0); step();
        while(hcount>0) begin idle(); retire_prefix(RETURNS); step(); end
        // Vary invalid/non-writing/x0 lanes, admission stalls, dependencies,
        // simultaneous return/allocation, completion and reverse recovery.
        for(int trial=0;trial<3000;trial++) begin
            idle();
            for(int l=0;l<LANES;l++) begin
                i_valid[l]=(random_word()%8)!=0; i_write[l]=(random_word()%5)!=0;
                i_rd[l*AW+:AW]=AW'(random_word()%ARCH);
                i_rs1[l*AW+:AW]=(l>0 && random_word()%2==0) ? i_rd[(l-1)*AW+:AW] : AW'(random_word()%ARCH);
                i_rs2[l*AW+:AW]=AW'(random_word()%ARCH);
            end
            for(int r=0;r<RESULTS;r++) begin
                automatic int p=1+int'(random_word()%(PHY-1));
                i_done[r]=!ref_free[p]; i_done_phy[r*PW+:PW]=PW'(p);
            end
            if(hcount>0 && random_word()%4==0) undo_latest();
            else begin
                if(random_word()%2==0) retire_prefix(1+int'(random_word()%RETURNS));
                accept_prefix(int'(random_word()%(LANES+1)));
            end
            step();
        end
        while(hcount>0) begin idle(); undo_latest(); step(); end
        idle(); step();
        assert(peak==((LANES<PHY-1)?LANES:PHY-1) && undos>0 && returned>0 && reused>0 && shortages>0 && raw>0 && waw>0);
        $display("PASS gen3 rename ARCH=%0d PHY=%0d LANES=%0d cycles=%0d peak=%0d undo=%0d returned=%0d reuse=%0d shortages=%0d RAW=%0d WAW=%0d",
            ARCH,PHY,LANES,cycles,peak,undos,returned,reused,shortages,raw,waw);
        $finish;
    end
    initial begin #200000; $fatal(1,"rename timeout"); end
endmodule
