`timescale 1ns/1ps
// Memory ABI v2: independent reservation, AGU, completion and transaction
// capacities. Bus requests are ordered; responses may optionally carry IDs.
module oryukdo_gen3_lsq #(
    parameter int DEPTH=32, SLOTS=128, TOKEN_W=39, ADDR_W=32, DATA_W=32,
    parameter int ALLOC_LANES=1, AGU_LANES=1, COMPLETE_LANES=1, OUTSTANDING=4,
    parameter bit TAGGED_RESPONSES=0,
    localparam int SLOT_W=(SLOTS>1)?$clog2(SLOTS):1, BYTES=DATA_W/8,
    localparam int ID_W=(OUTSTANDING>1)?$clog2(OUTSTANDING):1,
    localparam int RECLAIM=(ALLOC_LANES>COMPLETE_LANES)?ALLOC_LANES:COMPLETE_LANES
)(
    input wire clk, reset_n,
    input wire [ALLOC_LANES-1:0] i_reserve, i_allocate, i_store,
    input wire [ALLOC_LANES*TOKEN_W-1:0] i_token,
    output logic [ALLOC_LANES-1:0] o_allocate_ready,
    input wire [SLOTS-1:0] i_kill, i_confirm, i_safe,
    output logic o_kill_drained, o_confirmed_empty,
    input wire [AGU_LANES-1:0] i_agu_valid,
    output logic [AGU_LANES-1:0] o_agu_ready,
    input wire [AGU_LANES*TOKEN_W-1:0] i_agu_token,
    input wire [AGU_LANES*ADDR_W-1:0] i_agu_address, i_agu_tval,
    input wire [AGU_LANES*DATA_W-1:0] i_agu_data,
    input wire [AGU_LANES*BYTES-1:0] i_agu_mask,
    input wire [AGU_LANES-1:0] i_agu_nonspec, i_agu_fault,
    input wire [AGU_LANES*5-1:0] i_agu_cause,
    output logic o_serial_valid,
    output logic [TOKEN_W-1:0] o_serial_token,
    output logic [COMPLETE_LANES-1:0] o_complete_valid,
    input wire [COMPLETE_LANES-1:0] i_complete_ready,
    output logic [COMPLETE_LANES*TOKEN_W-1:0] o_complete_token,
    output logic [COMPLETE_LANES*DATA_W-1:0] o_complete_data,
    output logic [COMPLETE_LANES*ADDR_W-1:0] o_complete_tval,
    output logic [COMPLETE_LANES-1:0] o_complete_fault,
    output logic [COMPLETE_LANES*5-1:0] o_complete_cause,
    output wire o_request_valid,
    input wire i_request_ready,
    output wire o_request_store,
    output wire [ID_W-1:0] o_request_id,
    output wire [ADDR_W-1:0] o_request_address,
    output wire [DATA_W-1:0] o_request_data,
    output wire [BYTES-1:0] o_request_mask,
    input wire i_response_valid,
    output wire o_response_ready,
    input wire [ID_W-1:0] i_response_id,
    input wire [DATA_W-1:0] i_response_data,
    input wire i_response_fault,
    input wire [4:0] i_response_cause,
    output logic o_error_valid,
    input wire i_error_ready,
    output logic [ADDR_W-1:0] o_error_address,
    output logic [4:0] o_error_cause
);
    typedef struct packed {
        logic valid, store, prepared, done, finished, confirmed, fault, nonspec;
        logic completion_pending, completion_queued, bus_owned;
        logic [TOKEN_W-1:0] token;
        logic [ADDR_W-1:0] address, tval;
        logic [DATA_W-1:0] data, result_data;
        logic [BYTES-1:0] mask;
        logic [4:0] cause;
    } entry_t;
    typedef struct packed {
        logic valid, sent;
        integer entry;
        logic [DATA_W-1:0] forwarded;
        logic [BYTES-1:0] forwarded_mask;
    } transaction_t;
    entry_t q[DEPTH];
    transaction_t transactions[OUTSTANDING];
    integer head, tail, count, allocate_count, pop_count, offered_count;
    integer agu_index[AGU_LANES], allocate_index[ALLOC_LANES];
    integer complete_index[COMPLETE_LANES], fill_index[COMPLETE_LANES];
    logic [DEPTH-1:0] load_eligible, full_forward;
    localparam int ENTRY_W=$clog2(DEPTH), RANK_W=$clog2(DEPTH+1), PORT_RANK_W=$clog2(COMPLETE_LANES+1);
    logic [ENTRY_W-1:0] slot_entry[SLOTS];
    logic [SLOTS-1:0] slot_mapped;
    typedef struct packed {
        logic [TOKEN_W-1:0] token;
        logic [DATA_W-1:0] data;
        logic [ADDR_W-1:0] tval;
        logic fault;
        logic [4:0] cause;
    } completion_t;
    localparam int COMPLETE_W=$bits(completion_t);
    wire [DEPTH-1:0] completion_candidates, serial_candidates;
    wire [DEPTH*RANK_W-1:0] completion_rank, serial_rank;
    wire [COMPLETE_LANES-1:0] completion_open=~o_complete_valid|i_complete_ready;
    wire [COMPLETE_LANES*PORT_RANK_W-1:0] completion_port_rank;
    wire [DEPTH*COMPLETE_W-1:0] completion_payloads;
    wire [DEPTH*ENTRY_W-1:0] entry_numbers;
    wire [DEPTH*TOKEN_W-1:0] serial_tokens;
    wire [DEPTH-1:0] serial_pick;
    completion_t fill_packet[COMPLETE_LANES];
    logic [DATA_W-1:0] forwarded[DEPTH];
    logic [BYTES-1:0] forwarded_mask[DEPTH];
    integer request_entry, free_id, response_id;
    logic request_pending;
    logic [ID_W-1:0] request_id;
    integer response_order[OUTSTANDING], order_head, order_tail, order_count;
    function automatic logic killed(input integer p);
        return q[p].valid && !q[p].confirmed && i_kill[q[p].token[SLOT_W-1:0]];
    endfunction
    wire request_fire=o_request_valid && i_request_ready;
    wire response_fire=i_response_valid && o_response_ready;
    assign o_request_valid=reset_n && request_pending;
    assign o_request_id=request_id;
    assign o_request_store=q[transactions[request_id].entry].store;
    assign o_request_address=q[transactions[request_id].entry].address;
    assign o_request_data=q[transactions[request_id].entry].data;
    assign o_request_mask=q[transactions[request_id].entry].mask;
    // Response selection uses only registered transaction ownership. IDs are
    // not recycled until the response is consumed, including canceled Loads.
    always_comb begin
        response_id=TAGGED_RESPONSES ? int'(i_response_id) : response_order[order_head];
    end
    assign o_response_ready=reset_n && response_id<OUTSTANDING &&
        (TAGGED_RESPONSES || order_count!=0) && transactions[response_id].valid && transactions[response_id].sent &&
        (!q[transactions[response_id].entry].store || !o_error_valid || i_error_ready);
    // Rank eligible records by physical position and head. Wide payloads
    // are gathered directly from one-hot choices, not encoded then reread.
    oryukdo_gen3_ring_rank #(.N(DEPTH),.CW(RANK_W)) U_COMPLETION_RANK (
        .i_valid(completion_candidates),.i_head(ENTRY_W'(head)),.o_rank(completion_rank),.o_count());
    oryukdo_gen3_ring_rank #(.N(COMPLETE_LANES),.CW(PORT_RANK_W)) U_PORT_RANK (
        .i_valid(completion_open),.i_head('0),.o_rank(completion_port_rank),.o_count());
    oryukdo_gen3_ring_rank #(.N(DEPTH),.CW(RANK_W)) U_SERIAL_RANK (
        .i_valid(serial_candidates),.i_head(ENTRY_W'(head)),.o_rank(serial_rank),.o_count());
    for(genvar p=0;p<DEPTH;p++) begin : G_CANDIDATE
        wire occupied=((p>=head)?p-head:p+DEPTH-head)<count;
        assign completion_candidates[p]=occupied && q[p].valid && !q[p].finished &&
            q[p].completion_pending && !q[p].completion_queued && !killed(p);
        assign serial_candidates[p]=occupied && q[p].valid && !q[p].finished && !q[p].done &&
            q[p].nonspec && !q[p].store && q[p].prepared && !q[p].fault;
        assign serial_pick[p]=serial_candidates[p] && serial_rank[p*RANK_W+:RANK_W]==0;
        assign serial_tokens[p*TOKEN_W+:TOKEN_W]=q[p].token;
        assign entry_numbers[p*ENTRY_W+:ENTRY_W]=ENTRY_W'(p);
        assign completion_payloads[p*COMPLETE_W+:COMPLETE_W]={q[p].token,q[p].result_data,q[p].tval,q[p].fault,q[p].cause};
    end
    assign o_serial_valid=|serial_pick;
    oryukdo_gen3_onehot_mux #(.N(DEPTH),.WIDTH(TOKEN_W)) U_SERIAL_DATA (
        .i_select(serial_pick),.i_data(serial_tokens),.o_data(o_serial_token));
    for(genvar c=0;c<COMPLETE_LANES;c++) begin : G_COMPLETE_PICK
        wire [DEPTH-1:0] pick;
        wire [ENTRY_W-1:0] index;
        for(genvar p=0;p<DEPTH;p++) assign pick[p]=reset_n && completion_open[c] && completion_candidates[p] &&
            int'(completion_rank[p*RANK_W+:RANK_W])==int'(completion_port_rank[c*PORT_RANK_W+:PORT_RANK_W]);
        oryukdo_gen3_onehot_mux #(.N(DEPTH),.WIDTH(ENTRY_W)) U_INDEX (
            .i_select(pick),.i_data(entry_numbers),.o_data(index));
        oryukdo_gen3_onehot_mux #(.N(DEPTH),.WIDTH(COMPLETE_W)) U_DATA (
            .i_select(pick),.i_data(completion_payloads),.o_data(fill_packet[c]));
        assign fill_index[c]=(|pick)?int'(index):-1;
    end
    // Each reusable FDU slot points to its newest LSQ record. An old confirmed
    // Store may still occupy another record, but no longer needs an AGU result.
    for(genvar a=0;a<AGU_LANES;a++) begin : G_AGU_LOOKUP
        wire [SLOT_W-1:0] slot=i_agu_token[a*TOKEN_W+:SLOT_W];
        wire [ENTRY_W-1:0] entry=slot_entry[slot];
        wire [AGU_LANES-1:0] duplicate_before;
        wire hit=int'(slot)<SLOTS && slot_mapped[slot] && q[entry].valid && !q[entry].finished &&
            !q[entry].prepared && q[entry].token==i_agu_token[a*TOKEN_W+:TOKEN_W] && !killed(int'(entry));
        for(genvar prior=0;prior<AGU_LANES;prior++) assign duplicate_before[prior]=(prior<a) &&
            i_agu_valid[prior] && i_agu_token[prior*TOKEN_W+:TOKEN_W]==i_agu_token[a*TOKEN_W+:TOKEN_W];
        assign agu_index[a]=hit?int'(entry):-1;
        assign o_agu_ready[a]=reset_n && hit && !(|duplicate_before);
    end
    always_comb begin
        offered_count=0; o_allocate_ready='0;
        for(int l=0;l<ALLOC_LANES;l++) begin
            if(i_reserve[l]) offered_count++;
            o_allocate_ready[l]=reset_n && offered_count<=DEPTH-count;
        end
    end
    always_comb begin
        allocate_count=0;
        for(int l=0;l<ALLOC_LANES;l++) begin
            allocate_index[l]=(tail+allocate_count)%DEPTH;
            if(i_allocate[l]) allocate_count++;
        end
        pop_count=0;
        for(int n=0;n<RECLAIM;n++) if(n<count && pop_count==n && q[(head+n)%DEPTH].finished) pop_count++;
        o_kill_drained=1; o_confirmed_empty=1;
        for(int p=0;p<DEPTH;p++) begin
            if(killed(p) && !q[p].finished) o_kill_drained=0;
            if(q[p].valid && q[p].confirmed && !q[p].finished) o_confirmed_empty=0;
        end
        for(int c=0;c<COMPLETE_LANES;c++) if(o_complete_valid[c] && killed(complete_index[c])) o_kill_drained=0;
        for(int t=0;t<OUTSTANDING;t++) if(transactions[t].valid && killed(transactions[t].entry)) o_kill_drained=0;
    end
    // Independent address-known Loads overlap older Loads waiting for their
    // responses. Unknown addresses and overlapping reads retain order; no
    // speculative memory-dependence replay is assumed. Forwarding is per byte
    // and captures the youngest matching older Store, across window boundaries.
    wire [DEPTH-1:0] select_valid, select_prepared, select_store, select_done,
        select_finished, select_confirmed, select_fault, select_nonspec,
        select_pending, select_owned, select_killed, select_safe;
    wire [DEPTH*ADDR_W-1:0] select_address;
    wire [DEPTH*DATA_W-1:0] select_data, select_forwarded;
    wire [DEPTH*BYTES-1:0] select_mask, select_forwarded_mask;
    for(genvar p=0;p<DEPTH;p++) begin : G_SELECT_INPUT
        assign select_valid[p]=q[p].valid;
        assign select_prepared[p]=q[p].prepared;
        assign select_store[p]=q[p].store;
        assign select_done[p]=q[p].done;
        assign select_finished[p]=q[p].finished;
        assign select_confirmed[p]=q[p].confirmed;
        assign select_fault[p]=q[p].fault;
        assign select_nonspec[p]=q[p].nonspec;
        assign select_pending[p]=q[p].completion_pending;
        assign select_owned[p]=q[p].bus_owned;
        assign select_killed[p]=killed(p);
        assign select_safe[p]=i_safe[q[p].token[SLOT_W-1:0]];
        assign select_address[p*ADDR_W+:ADDR_W]=q[p].address;
        assign select_data[p*DATA_W+:DATA_W]=q[p].data;
        assign select_mask[p*BYTES+:BYTES]=q[p].mask;
        assign forwarded[p]=select_forwarded[p*DATA_W+:DATA_W];
        assign forwarded_mask[p]=select_forwarded_mask[p*BYTES+:BYTES];
    end
    oryukdo_gen3_lsq_select #(.DEPTH(DEPTH),.ADDR_W(ADDR_W),.DATA_W(DATA_W)) U_SELECT (
        .i_head(head),.i_count(count),.i_valid(select_valid),.i_prepared(select_prepared),
        .i_store(select_store),.i_done(select_done),.i_finished(select_finished),
        .i_confirmed(select_confirmed),.i_fault(select_fault),.i_nonspec(select_nonspec),
        .i_pending(select_pending),.i_owned(select_owned),.i_killed(select_killed),.i_safe(select_safe),
        .i_address(select_address),.i_data(select_data),.i_mask(select_mask),.i_error(o_error_valid),
        .o_load_eligible(load_eligible),.o_full_forward(full_forward),
        .o_forwarded(select_forwarded),.o_forwarded_mask(select_forwarded_mask),.o_request_entry(request_entry));
    always_comb begin
        free_id=-1;
        for(int t=0;t<OUTSTANDING;t++) if(free_id<0 && !transactions[t].valid) free_id=t;
    end
    always_ff @(posedge clk or negedge reset_n) begin
        if(!reset_n) begin
            head<=0; tail<=0; count<=0; order_head<=0; order_tail<=0; order_count<=0;
            request_pending<=0; request_id<='0; slot_mapped<='0;
            o_complete_valid<='0; o_complete_token<='0; o_complete_data<='0;
            o_complete_fault<='0; o_complete_cause<='0; o_complete_tval<='0;
            o_error_valid<=0; o_error_address<='0; o_error_cause<='0;
            for(int p=0;p<DEPTH;p++) q[p]<='0;
            for(int c=0;c<COMPLETE_LANES;c++) complete_index[c]<=0;
            for(int t=0;t<OUTSTANDING;t++) begin transactions[t]<='0; response_order[t]<=0; end
        end else begin
            if(o_error_valid && i_error_ready) o_error_valid<=0;
            count<=count+allocate_count-pop_count;
            head<=(head+pop_count)%DEPTH; tail<=(tail+allocate_count)%DEPTH;
            for(int n=0;n<RECLAIM;n++) if(n<pop_count) q[(head+n)%DEPTH].valid<=0;
            for(int l=0;l<ALLOC_LANES;l++) if(i_allocate[l]) begin
                slot_entry[i_token[l*TOKEN_W+:SLOT_W]]<=ENTRY_W'(allocate_index[l]);
                slot_mapped[i_token[l*TOKEN_W+:SLOT_W]]<=1;
                q[allocate_index[l]]<='{valid:1'b1,store:i_store[l],token:i_token[l*TOKEN_W+:TOKEN_W],default:'0};
            end
            for(int a=0;a<AGU_LANES;a++) if(i_agu_valid[a] && o_agu_ready[a]) begin
                q[agu_index[a]].prepared<=1;
                q[agu_index[a]].address<=i_agu_address[a*ADDR_W+:ADDR_W]; q[agu_index[a]].tval<=i_agu_tval[a*ADDR_W+:ADDR_W];
                q[agu_index[a]].data<=i_agu_data[a*DATA_W+:DATA_W]; q[agu_index[a]].mask<=i_agu_mask[a*BYTES+:BYTES];
                q[agu_index[a]].nonspec<=i_agu_nonspec[a]; q[agu_index[a]].fault<=i_agu_fault[a]; q[agu_index[a]].cause<=i_agu_cause[a*5+:5];
                if(q[agu_index[a]].store || i_agu_fault[a]) q[agu_index[a]].completion_pending<=1;
            end
            for(int c=0;c<COMPLETE_LANES;c++) begin
                if(o_complete_valid[c] && i_complete_ready[c]) begin
                    o_complete_valid[c]<=0; q[complete_index[c]].done<=1;
                    if(!q[complete_index[c]].store || o_complete_fault[c]) q[complete_index[c]].finished<=1;
                end
                if(fill_index[c]>=0) begin
                    o_complete_valid[c]<=1; complete_index[c]<=fill_index[c];
                    o_complete_token[c*TOKEN_W+:TOKEN_W]<=fill_packet[c].token;
                    o_complete_data[c*DATA_W+:DATA_W]<=fill_packet[c].data;
                    o_complete_tval[c*ADDR_W+:ADDR_W]<=fill_packet[c].tval;
                    o_complete_fault[c]<=fill_packet[c].fault; o_complete_cause[c*5+:5]<=fill_packet[c].cause;
                    q[fill_index[c]].completion_queued<=1;
                end
                if(o_complete_valid[c] && killed(complete_index[c])) o_complete_valid[c]<=0;
            end
            for(int p=0;p<DEPTH;p++) if(load_eligible[p] && full_forward[p]) begin
                q[p].completion_pending<=1; q[p].result_data<=forwarded[p];
            end
            if(request_fire) begin
                request_pending<=0; transactions[request_id].sent<=1;
                if(!TAGGED_RESPONSES) begin response_order[order_tail]<=int'(request_id); order_tail<=(order_tail+1)%OUTSTANDING; end
            end
            if(!TAGGED_RESPONSES) order_count<=order_count+int'(request_fire)-int'(response_fire);
            if((!request_pending || request_fire) && free_id>=0 && request_entry>=0) begin
                request_pending<=1; request_id<=ID_W'(free_id);
                transactions[free_id]<='{valid:1'b1,sent:1'b0,entry:request_entry,
                    forwarded:forwarded[request_entry],forwarded_mask:forwarded_mask[request_entry]};
                q[request_entry].bus_owned<=1;
            end
            if(response_fire) begin
                transactions[response_id].valid<=0;
                if(!TAGGED_RESPONSES) order_head<=(order_head+1)%OUTSTANDING;
                if(q[transactions[response_id].entry].store) begin
                    q[transactions[response_id].entry].finished<=1;
                    if(i_response_fault) begin
                        o_error_valid<=1; o_error_address<=q[transactions[response_id].entry].address; o_error_cause<=i_response_cause;
                    end
                end else if(killed(transactions[response_id].entry)) q[transactions[response_id].entry].finished<=1;
                else begin
                    q[transactions[response_id].entry].completion_pending<=1;
                    q[transactions[response_id].entry].result_data<=i_response_data;
                    for(int b=0;b<BYTES;b++) if(transactions[response_id].forwarded_mask[b])
                        q[transactions[response_id].entry].result_data[b*8+:8]<=transactions[response_id].forwarded[b*8+:8];
                    q[transactions[response_id].entry].fault<=i_response_fault; q[transactions[response_id].entry].cause<=i_response_cause;
                end
            end
            for(int p=0;p<DEPTH;p++) if(q[p].valid) begin
                if(i_confirm[q[p].token[SLOT_W-1:0]] && !killed(p)) q[p].confirmed<=1;
                if(killed(p) && !q[p].bus_owned) q[p].finished<=1;
                // A response may have completed before the kill reached LSQ.
                if(killed(p) && q[p].completion_pending) q[p].finished<=1;
            end
        end
    end
    // synthesis translate_off
    initial if(DEPTH<2 || SLOTS<2 || TOKEN_W<=SLOT_W || DATA_W<8 || DATA_W%8!=0 ||
        ALLOC_LANES<1 || AGU_LANES<1 || COMPLETE_LANES<1 || OUTSTANDING<1) $fatal(1,"Invalid LSQ dimensions");
    always @(posedge clk) if(reset_n) begin
        assert(count>=0 && count<=DEPTH);
        assert(order_count>=0 && order_count<=OUTSTANDING);
        if(o_request_valid && o_request_store) assert(q[transactions[request_id].entry].confirmed);
        for(int l=0;l<ALLOC_LANES;l++) if(i_allocate[l]) begin
            automatic int slot=int'(i_token[l*TOKEN_W+:SLOT_W]);
            assert(i_reserve[l] && o_allocate_ready[l] && slot<SLOTS);
            // A reclaimed entry may already belong to a different slot.
            if(slot_mapped[slot]) assert(!q[slot_entry[slot]].valid ||
                q[slot_entry[slot]].token[SLOT_W-1:0]!=SLOT_W'(slot) || q[slot_entry[slot]].finished ||
                q[slot_entry[slot]].prepared || killed(int'(slot_entry[slot])));
            for(int p=0;p<l;p++) if(i_allocate[p]) assert(i_token[p*TOKEN_W+:SLOT_W]!=i_token[l*TOKEN_W+:SLOT_W]);
        end
        for(int c=0;c<COMPLETE_LANES;c++) for(int p=0;p<c;p++) if(o_complete_valid[c] && o_complete_valid[p])
            assert(o_complete_token[c*TOKEN_W+:TOKEN_W]!=o_complete_token[p*TOKEN_W+:TOKEN_W]);
    end
    // synthesis translate_on
endmodule

// Pure combinational selection, separated from transaction/queue state.
// Physical entries are wired directly: no head-rotated array reads. The age
// key is computed once per entry, then shared by all byte selection trees.
module oryukdo_gen3_lsq_select #(
    parameter int DEPTH=32, ADDR_W=32, DATA_W=32,
    localparam int BYTES=DATA_W/8, RW=(DEPTH>1)?$clog2(DEPTH):1,
    localparam int LEAVES=1<<$clog2(DEPTH)
)(
    input integer i_head, i_count,
    input wire [DEPTH-1:0] i_valid, i_prepared, i_store, i_done,
        i_finished, i_confirmed, i_fault, i_nonspec, i_pending, i_owned, i_killed, i_safe,
    input wire [DEPTH*ADDR_W-1:0] i_address,
    input wire [DEPTH*DATA_W-1:0] i_data,
    input wire [DEPTH*BYTES-1:0] i_mask,
    input wire i_error,
    output wire [DEPTH-1:0] o_load_eligible, o_full_forward,
    output wire [DEPTH*DATA_W-1:0] o_forwarded,
    output wire [DEPTH*BYTES-1:0] o_forwarded_mask,
    output wire signed [31:0] o_request_entry
);
    typedef struct packed {
        logic valid;
        logic [RW-1:0] age;
        logic [7:0] data;
    } byte_choice_t;
    typedef struct packed {
        logic valid;
        logic [RW-1:0] age, entry;
    } request_choice_t;
    wire [RW-1:0] age[DEPTH];
    wire [DEPTH-1:0] live_entry, request_eligible;
    wire [ADDR_W-1:0] byte_address[DEPTH][BYTES];
    for(genvar p=0;p<DEPTH;p++) begin : G_ENTRY
        assign age[p]=RW'(p>=i_head ? p-i_head : p+DEPTH-i_head);
        assign live_entry[p]=int'(age[p])<i_count && i_valid[p] && !i_finished[p] && !i_killed[p];
        for(genvar b=0;b<BYTES;b++) begin : G_ADDRESS
            assign byte_address[p][b]=i_address[p*ADDR_W+:ADDR_W]+ADDR_W'(b);
        end
        wire [DEPTH-1:0] older_live, block_cause, unordered_store;
        wire [BYTES*BYTES-1:0] byte_match[DEPTH];
        wire blocked, older_finished, store_ordered;
        assign blocked=|block_cause;
        assign older_finished=!(|older_live);
        assign store_ordered=!(|unordered_store);
        for(genvar k=0;k<DEPTH;k++) begin : G_PRIOR
            wire read_overlap;
            assign older_live[k]=live_entry[k] && age[k]<age[p];
            for(genvar b=0;b<BYTES;b++) begin : G_TARGET_BYTE
                for(genvar s=0;s<BYTES;s++) begin : G_SOURCE_BYTE
                    assign byte_match[k][b*BYTES+s]=i_mask[k*BYTES+s] &&
                        byte_address[k][s]==byte_address[p][b];
                end
            end
            wire [BYTES-1:0] overlap_byte;
            for(genvar b=0;b<BYTES;b++) begin : G_OVERLAP
                assign overlap_byte[b]=i_mask[p*BYTES+b] && (|byte_match[k][b*BYTES+:BYTES]);
            end
            assign read_overlap=|overlap_byte;
            assign block_cause[k]=older_live[k] && (!i_prepared[k] || i_nonspec[k] ||
                (i_store[k] && i_fault[k]) || (!i_store[k] && i_prepared[k] && !i_done[k] && read_overlap));
            assign unordered_store[k]=older_live[k] && i_store[k] && !i_owned[k];
        end
        for(genvar b=0;b<BYTES;b++) begin : G_FORWARD_BYTE
            byte_choice_t tree[2*LEAVES];
            always_comb begin
                tree[0]='0;
                for(int k=0;k<LEAVES;k++) begin
                    tree[LEAVES+k]='0;
                    if(k<DEPTH) begin
                        tree[LEAVES+k].age=age[k];
                        // At normal address widths at most one source byte
                        // matches. Preserve highest-byte priority even if the
                        // parameterized address space wraps within one datum.
                        for(int s=0;s<BYTES;s++) if(older_live[k] && i_store[k] &&
                            i_prepared[k] && !i_fault[k] && !i_nonspec[p] &&
                            byte_match[k][b*BYTES+s]) begin
                            tree[LEAVES+k].valid=1;
                            tree[LEAVES+k].data=i_data[k*DATA_W+s*8+:8];
                        end
                    end
                end
                // Youngest older matching Store, independently for each byte.
                for(int n=LEAVES-1;n>0;n--) begin
                    if(tree[2*n].valid && (!tree[2*n+1].valid || tree[2*n].age>tree[2*n+1].age))
                        tree[n]=tree[2*n];
                    else tree[n]=tree[2*n+1];
                end
            end
            assign o_forwarded_mask[p*BYTES+b]=tree[1].valid;
            assign o_forwarded[p*DATA_W+b*8+:8]=tree[1].data;
        end
        wire can_start;
        assign can_start=live_entry[p] && i_prepared[p] && !i_fault[p] && !i_owned[p];
        assign o_load_eligible[p]=can_start && !i_store[p] && !i_pending[p] && !i_done[p] && !blocked &&
            (!i_nonspec[p] || (older_finished && i_safe[p]));
        assign o_full_forward[p]=o_load_eligible[p] && !i_nonspec[p] &&
            (o_forwarded_mask[p*BYTES+:BYTES] & i_mask[p*BYTES+:BYTES])==i_mask[p*BYTES+:BYTES];
        assign request_eligible[p]=can_start &&
            ((i_store[p] && i_done[p] && i_confirmed[p] && store_ordered && !blocked &&
                (!i_nonspec[p] || older_finished) && !i_error) || (o_load_eligible[p] && !o_full_forward[p]));
    end
    request_choice_t request_tree[2*LEAVES];
    always_comb begin
        request_tree[0]='0;
        for(int p=0;p<LEAVES;p++) begin
            request_tree[LEAVES+p]='0;
            if(p<DEPTH) request_tree[LEAVES+p]='{valid:request_eligible[p],age:age[p],entry:RW'(p)};
        end
        // Oldest eligible external request; forwarding remains parallel.
        for(int n=LEAVES-1;n>0;n--) begin
            if(request_tree[2*n].valid && (!request_tree[2*n+1].valid || request_tree[2*n].age<request_tree[2*n+1].age))
                request_tree[n]=request_tree[2*n];
            else request_tree[n]=request_tree[2*n+1];
        end
    end
    assign o_request_entry=request_tree[1].valid ? int'(request_tree[1].entry) : -1;
endmodule
