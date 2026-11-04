`timescale 1ns/1ps
// Differential combinational test. The reference retains the old serial
// program-order algorithm; the DUT uses physical-index comparisons and trees.
module tb_gen3_lsq_select;
    parameter int DEPTH=32, ADDR_W=8, DATA_W=32;
    localparam int BYTES=DATA_W/8;
    integer i_head, i_count;
    logic [DEPTH-1:0] i_valid, i_prepared, i_store, i_done, i_finished, i_confirmed,
        i_fault, i_nonspec, i_pending, i_owned, i_killed, i_safe;
    logic [DEPTH*ADDR_W-1:0] i_address;
    logic [DEPTH*DATA_W-1:0] i_data;
    logic [DEPTH*BYTES-1:0] i_mask;
    logic i_error;
    wire [DEPTH-1:0] o_load_eligible, o_full_forward;
    wire [DEPTH*DATA_W-1:0] o_forwarded;
    wire [DEPTH*BYTES-1:0] o_forwarded_mask;
    wire signed [31:0] o_request_entry;
    logic [DEPTH-1:0] expected_eligible, expected_full;
    logic [DEPTH*DATA_W-1:0] expected_data;
    logic [DEPTH*BYTES-1:0] expected_mask;
    integer expected_request;
    logic [31:0] rng=32'h8392ab17;
    integer samples=0, with_forward=0, with_request=0, partial_forward=0, full_forward=0;
    oryukdo_gen3_lsq_select #(.DEPTH(DEPTH),.ADDR_W(ADDR_W),.DATA_W(DATA_W)) dut (.*);
    function automatic logic [31:0] random_word;
        rng^=rng<<13; rng^=rng>>17; rng^=rng<<5;
        return rng;
    endfunction
    task automatic reference_select;
        expected_eligible=0; expected_full=0; expected_data=0; expected_mask=0; expected_request=-1;
        for(int n=0;n<DEPTH;n++) begin
            automatic int p=(i_head+n)%DEPTH;
            automatic bit blocked=0, older_finished=1, store_ordered=1;
            for(int k=0;k<DEPTH;k++) begin
                automatic int prior=(i_head+k)%DEPTH;
                if(k<n && k<i_count && i_valid[prior] && !i_finished[prior] && !i_killed[prior]) begin
                    older_finished=0;
                    if(!i_prepared[prior] || i_nonspec[prior] || (i_store[prior] && i_fault[prior])) blocked=1;
                    if(!i_store[prior] && i_prepared[prior] && !i_done[prior])
                        for(int b=0;b<BYTES;b++) for(int s=0;s<BYTES;s++)
                            if(i_mask[prior*BYTES+s] && i_mask[p*BYTES+b] &&
                                ADDR_W'(i_address[prior*ADDR_W+:ADDR_W]+ADDR_W'(s))==ADDR_W'(i_address[p*ADDR_W+:ADDR_W]+ADDR_W'(b))) blocked=1;
                    if(i_store[prior] && !i_owned[prior]) store_ordered=0;
                    if(i_store[prior] && i_prepared[prior] && !i_fault[prior] && !i_nonspec[p])
                        for(int b=0;b<BYTES;b++) for(int s=0;s<BYTES;s++)
                            if(i_mask[prior*BYTES+s] &&
                                ADDR_W'(i_address[prior*ADDR_W+:ADDR_W]+ADDR_W'(s))==ADDR_W'(i_address[p*ADDR_W+:ADDR_W]+ADDR_W'(b))) begin
                                expected_data[p*DATA_W+b*8+:8]=i_data[prior*DATA_W+s*8+:8]; expected_mask[p*BYTES+b]=1;
                            end
                end
            end
            if(n<i_count && i_valid[p] && !i_finished[p] && i_prepared[p] && !i_fault[p] && !i_owned[p] && !i_killed[p]) begin
                if(!i_store[p] && !i_pending[p] && !i_done[p] && !blocked && (!i_nonspec[p] || (older_finished && i_safe[p]))) begin
                    expected_eligible[p]=1;
                    expected_full[p]=!i_nonspec[p] && (expected_mask[p*BYTES+:BYTES] & i_mask[p*BYTES+:BYTES])==i_mask[p*BYTES+:BYTES];
                end
                if(expected_request<0 && ((i_store[p] && i_done[p] && i_confirmed[p] && store_ordered && !blocked &&
                    (!i_nonspec[p] || older_finished) && !i_error) || (expected_eligible[p] && !expected_full[p]))) expected_request=p;
            end
        end
    endtask
    task automatic check;
        reference_select(); #1;
        assert(o_forwarded===expected_data && o_forwarded_mask===expected_mask)
            else $fatal(1,"forward mismatch sample=%0d head=%0d",samples,i_head);
        assert(o_load_eligible===expected_eligible && o_full_forward===expected_full)
            else $fatal(1,"eligibility mismatch sample=%0d head=%0d",samples,i_head);
        assert(o_request_entry==expected_request)
            else $fatal(1,"request mismatch sample=%0d head=%0d got=%0d expected=%0d",samples,i_head,o_request_entry,expected_request);
        samples++;
        if(|o_forwarded_mask) with_forward++;
        if(o_request_entry>=0) with_request++;
        if(|o_full_forward) full_forward++;
        for(int p=0;p<DEPTH;p++) if(o_load_eligible[p] && !o_full_forward[p] && |o_forwarded_mask[p*BYTES+:BYTES]) partial_forward++;
    endtask
    task automatic clean;
        i_valid='1; i_prepared='1; i_store=0; i_done=0; i_finished=0; i_confirmed=0;
        i_fault=0; i_nonspec=0; i_pending=0; i_owned=0; i_killed=0; i_safe='1;
        i_address=0; i_data=0; i_mask='1; i_error=0;
    endtask
    initial begin
        // Every head position: younger matching Store wins even across wrap.
        for(int h=0;h<DEPTH;h++) begin
            automatic int target=(h+DEPTH-1)%DEPTH;
            i_head=h; i_count=DEPTH; clean();
            for(int n=0;n<DEPTH-1;n++) begin
                automatic int p=(h+n)%DEPTH;
                i_store[p]=1; i_done[p]=1;
                for(int b=0;b<BYTES;b++) i_data[p*DATA_W+b*8+:8]=8'(n*BYTES+b+1);
            end
            check(); assert(o_full_forward[target]);
            for(int b=0;b<BYTES;b++) assert(o_forwarded[target*DATA_W+b*8+:8]==8'((DEPTH-2)*BYTES+b+1));
            // A subset of byte lanes forwards; remaining bytes need memory.
            for(int p=0;p<DEPTH;p++) if(i_store[p]) i_mask[p*BYTES+:BYTES]=BYTES'(1);
            check(); assert(!o_full_forward[target] && o_request_entry==target);
            // Unknown address, fault and nonspec older entries must block.
            i_prepared[h]=0; check(); assert(!o_load_eligible[target]);
            i_prepared[h]=1; i_fault[h]=1; check(); assert(!o_load_eligible[target]);
            i_fault[h]=0; i_nonspec[h]=1; check(); assert(!o_load_eligible[target]);
            i_killed[h]=1; check();
            // Adjacent addresses and arithmetic wrap at the address boundary.
            i_nonspec=0; i_killed=0;
            for(int n=0;n<DEPTH;n++) i_address[((h+n)%DEPTH)*ADDR_W+:ADDR_W]=ADDR_W'(-BYTES+n%BYTES);
            check();
        end
        // Deterministic snapshots, including padded tree leaves, killed and
        // confirmed records, partial masks, errors, and outstanding owners.
        for(int trial=0;trial<6000;trial++) begin
            i_head=int'(random_word()%DEPTH); i_count=int'(random_word()%(DEPTH+1)); clean();
            i_error=(random_word()%8)==0;
            for(int p=0;p<DEPTH;p++) begin
                automatic logic [31:0] flags=random_word();
                i_valid[p]=flags[0] || flags[1]; i_store[p]=flags[2]; i_done[p]=flags[3];
                i_prepared[p]=flags[4] || flags[5]; i_finished[p]=flags[6] && flags[7];
                i_confirmed[p]=flags[8]; i_fault[p]=flags[9] && flags[10] && flags[11];
                i_nonspec[p]=flags[12] && flags[13] && flags[14]; i_pending[p]=flags[15] && flags[16];
                i_owned[p]=flags[17] && flags[18]; i_killed[p]=flags[19] && flags[20]; i_safe[p]=flags[21];
                // Dense address overlap and near-overflow addresses are common.
                i_address[p*ADDR_W+:ADDR_W]=ADDR_W'(random_word()%16-4);
                for(int b=0;b<BYTES;b++) begin
                    i_data[p*DATA_W+b*8+:8]=8'(random_word());
                    i_mask[p*BYTES+b]=1'(random_word());
                end
            end
            check();
        end
        assert(with_forward>0 && with_request>0 && full_forward>0 && partial_forward>0);
        $display("PASS gen3 LSQ selector DEPTH=%0d DATA=%0d ADDR=%0d samples=%0d forward=%0d request=%0d full=%0d partial=%0d",
            DEPTH,DATA_W,ADDR_W,samples,with_forward,with_request,full_forward,partial_forward);
        $finish;
    end
endmodule
