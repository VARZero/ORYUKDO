`timescale 1ns/1ps
// One FDU per Flow Window. Shared controller owns ordered window confirmation,
// reverse rename undo and exception-prefix cutting. EX/PRF remain external.
module oryukdo_gen3_fcl #(
    parameter int PC_W=32, DATA_W=32, IMM_W=32, UOP_W=5,
    parameter int ARCH=32, PHY=64, WINDOWS=8, WINDOW_SIZE=16,
    parameter int DECODE=2, DISPATCH=DECODE, RETURNS=DECODE, AGU_LANES=1, MEM_RESULTS=1, EX_RESULTS=EX_LANES,
    parameter int PATHS=3, EX_LANES=3, GEN_W=32, EPOCH_W=32, PC_STEP=4,
    localparam int SLOTS=WINDOWS*WINDOW_SIZE,
    localparam int SW=(SLOTS>1)?$clog2(SLOTS):1, TW=SW+GEN_W,
    localparam int FW=(WINDOWS>1)?$clog2(WINDOWS):1,
    localparam int AW=$clog2(ARCH), PW=$clog2(PHY), XW=$clog2(PATHS),
    localparam int EX_W=PC_W+TW+FW+XW+UOP_W+IMM_W+3*PW,
    localparam int OW=(WINDOW_SIZE>1)?$clog2(WINDOW_SIZE):1,
    localparam int EVENT_LEAVES=1<<$clog2(WINDOWS),
    localparam int RESULTS=EX_RESULTS+MEM_RESULTS
)(
    input wire clk, reset_n,
    input wire [PC_W-1:0] i_reset_pc,
    output logic [PC_W-1:0] o_fetch_pc,
    output logic [EPOCH_W-1:0] o_fetch_epoch,
    input wire [DECODE-1:0] i_decode_valid,
    output logic [DECODE-1:0] o_decode_ready,
    input wire [EPOCH_W-1:0] i_decode_epoch,
    input wire [DECODE*(PC_W)-1:0] i_decode_pc,
    input wire [DECODE*(XW)-1:0] i_decode_path,
    input wire [DECODE*(UOP_W)-1:0] i_decode_uop,
    input wire [DECODE*(IMM_W)-1:0] i_decode_imm,
    input wire [DECODE*(AW)-1:0] i_decode_rd, i_decode_rs1, i_decode_rs2,
    input wire [DECODE-1:0] i_decode_write, i_decode_control, i_decode_memory, i_decode_store,
    input wire [DECODE-1:0] i_decode_csr, i_decode_end, i_decode_fault,
    input wire [DECODE*5-1:0] i_decode_cause,
    input wire [DECODE*(PC_W)-1:0] i_decode_tval,
    output wire o_predict_valid,
    input wire i_predict_ready,
    output wire [PC_W-1:0] o_predict_pc,
    output wire [EPOCH_W-1:0] o_predict_epoch,
    input wire i_prediction_valid,
    output wire o_prediction_ready,
    input wire [PC_W-1:0] i_prediction_pc, i_prediction_next,
    input wire [EPOCH_W-1:0] i_prediction_epoch,
    output logic o_predict_update_valid,
    output logic [PC_W-1:0] o_predict_update_pc, o_predict_update_next,
    // Existing EULSUKDO backend sees an opaque {token,PC} in its PC field.
    output wire o_backend_reset_n,
    output logic [DISPATCH-1:0] o_dispatch_valid,
    input wire [DISPATCH-1:0] i_dispatch_ready,
    output logic [DISPATCH*(EX_W+2)-1:0] o_dispatch_data,
    output wire [PHY-1:0] o_phy_ready,
    input wire [EX_LANES-1:0] i_rs_valid,
    output logic [EX_LANES-1:0] o_rs_get,
    input wire [EX_LANES*EX_W-1:0] i_rs_data,
    output logic [EX_LANES-1:0] o_ex_valid,
    input wire [EX_LANES-1:0] i_ex_ready,
    output wire [EX_LANES*EX_W-1:0] o_ex_data,
    output logic [EX_LANES*TW-1:0] o_ex_token,
    output logic [EX_LANES-1:0] o_ex_memory, o_ex_store, o_ex_csr,
    input wire [RESULTS-1:0] i_result_valid, i_result_fault,
    input wire [RESULTS*TW-1:0] i_result_token,
    input wire [RESULTS*DATA_W-1:0] i_result_data,
    input wire [RESULTS*PC_W-1:0] i_result_next, i_result_tval,
    input wire [RESULTS*5-1:0] i_result_cause,
    output wire [RESULTS-1:0] o_result_ready,
    // EX may finish killed work normally or explicitly acknowledge cancel.
    input wire [EX_LANES-1:0] i_cancel_valid,
    input wire [EX_LANES*TW-1:0] i_cancel_token,
    output logic [RESULTS-1:0] o_wb_valid,
    output logic [RESULTS*PW-1:0] o_wb_phy,
    output wire [RESULTS*DATA_W-1:0] o_wb_data,
    output logic [RESULTS*UOP_W-1:0] o_wb_uop,
    output logic [DECODE-1:0] o_mem_reserve, o_mem_allocate, o_mem_store,
    output logic [DECODE*TW-1:0] o_mem_token,
    input wire [DECODE-1:0] i_mem_allocate_ready,
    output logic [SLOTS-1:0] o_kill, o_confirm, o_safe,
    input wire i_mem_kill_drained, i_mem_confirmed_empty,
    input wire i_serial_valid,
    input wire [TW-1:0] i_serial_token,
    input wire [AGU_LANES-1:0] i_agu_valid,
    input wire [AGU_LANES*TW-1:0] i_agu_token,
    input wire [AGU_LANES-1:0] i_agu_ready,
    output logic [AGU_LANES-1:0] o_agu_live, o_agu_drop,
    input wire i_interrupt,
    input wire [4:0] i_interrupt_cause,
    input wire [PC_W-1:0] i_trap_vector,
    output logic o_redirect, o_trap, o_trap_interrupt,
    output logic [PC_W-1:0] o_redirect_pc, o_trap_pc, o_trap_tval,
    output logic [4:0] o_trap_cause,
    output logic o_window_confirm,
    output logic [FW-1:0] o_confirm_window,
    output wire o_recovering
);
    typedef struct packed {
        logic valid, killed, undone, queued, started, outstanding, done, fault, wrong;
        logic writes, control, memory_op, store, csr, irrevocable;
        logic [GEN_W-1:0] generation;
        logic [AW-1:0] arch;
        logic [PW-1:0] old_phy, new_phy;
        logic [EX_W-1:0] packet;
        logic [PC_W-1:0] pc, predicted;
    } instruction_t;
    instruction_t ins[SLOTS];
    // FDU metadata is per window; per-instruction fields are completion bits
    // and undo history, not independent retirement machines.
    logic [WINDOWS-1:0] active, closed;
    integer used[WINDOWS];
    integer head, tail, release_index, undo_cursor;
    typedef enum logic [2:0] {BOOT, RUN, RELEASE, CLEAN, UNDO, RESTART} state_t;
    state_t state;
    logic pred_wait, pred_have, csr_barrier, recovery_wait;
    logic [PC_W-1:0] prediction;
    logic trap_pending, interrupt_pending;
    logic [4:0] interrupt_cause;
    integer boundary_slot;
    logic boundary_fault, boundary_interrupt, event_interrupt, any_irrevocable;
    logic [PC_W-1:0] boundary_pc, boundary_next, boundary_tval;
    logic [4:0] boundary_cause;
    logic [DECODE-1:0] rename_available, admit, write_rd;
    logic undo_valid;
    logic [RETURNS-1:0] free_valid;
    logic [DECODE*PW-1:0] new_phy, old_phy, rs1_phy, rs2_phy;
    logic [AW-1:0] undo_arch;
    logic [PW-1:0] undo_old, undo_new;
    logic [RETURNS*PW-1:0] free_old;
    integer allocation_slot[DECODE], allocation_flow[DECODE], dispatch_slot[DISPATCH];
    integer event_slot, event_window, event_offset, undo_slot, prediction_lane, next_tail;
    // Allocation-order FIFO contains slot IDs only; packets remain in the FDU.
    localparam int DQ_CW=$clog2(SLOTS+1);
    logic [SW-1:0] dispatch_queue[SLOTS];
    logic [SW-1:0] dispatch_read, dispatch_write;
    logic [DQ_CW-1:0] dispatch_pending;
    integer dispatch_push, dispatch_pop;
    logic dispatch_open;
    function automatic integer queue_index(input integer base, input integer offset);
        return (base+offset)%SLOTS;
    endfunction
    // One pending event per FDU, addressed directly by the result token.
    // Within a window only the reported offsets compete, never all slots.
    typedef struct packed {
        logic valid, fault;
        logic [FW-1:0] flow;
        logic [OW-1:0] offset;
        logic [PC_W-1:0] next_pc, tval;
        logic [4:0] cause;
    } window_event_t;
    window_event_t window_event[WINDOWS], window_candidate[WINDOWS];
    window_event_t event_tree[2*EVENT_LEAVES];
    logic [WINDOWS-1:0] younger_windows;
    integer interrupt_window, training_window;
    logic [OW-1:0] training_offset;
    logic [WINDOWS-1:0] next_active, next_closed;
    integer next_used[WINDOWS];
    logic [PC_W-1:0] admission_next_pc, prediction_pc;
    logic admission_open;
    logic event_valid, event_fault, prefix_done, window_done, all_empty, outstanding_killed;
    logic [PC_W-1:0] event_next, event_tval;
    logic [4:0] event_cause;
    logic [RESULTS-1:0] terminal, accepted;
    logic [SLOTS-1:0] event_kill;
    function automatic integer next_window(input integer w); return w==WINDOWS-1 ? 0 : w+1; endfunction
    function automatic logic older_window(input integer a, input integer b);
        // Ring age relative to head; no per-slot rank/modulo arithmetic.
        if((a<head)!=(b<head)) return a>=head;
        return a<b;
    endfunction
    function automatic [TW-1:0] token(input integer s); return {ins[s].generation,SW'(s)}; endfunction
    // Shared narrow lookup ports. Storage remains in ins; field buses describe
    // window-local reads explicitly instead of repeatedly selecting full slots.
    typedef struct packed {
        logic valid, killed, started, outstanding, done, fault, wrong, control,
            writes, memory_op, store, csr, irrevocable;
        logic [GEN_W-1:0] generation;
    } status_t;
    typedef struct packed {
        logic [PC_W-1:0] pc, predicted;
        logic [PW-1:0] new_phy;
        logic [UOP_W-1:0] uop;
    } result_info_t;
    localparam int RS_PORT=RESULTS, AGU_PORT=RS_PORT+EX_LANES,
        CANCEL_PORT=AGU_PORT+AGU_LANES, SERIAL_PORT=CANCEL_PORT+EX_LANES, READ_PORTS=SERIAL_PORT+1,
        STATUS_W=$bits(status_t), RESULT_INFO_W=$bits(result_info_t);
    wire [SLOTS*STATUS_W-1:0] status_fields;
    wire [SLOTS*RESULT_INFO_W-1:0] result_fields;
    wire [SLOTS*EX_W-1:0] packet_fields;
    wire [TW-1:0] read_token[READ_PORTS];
    status_t read_status[READ_PORTS];
    result_info_t result_info[RESULTS];
    wire [READ_PORTS-1:0] token_live;
    wire [EX_W-1:0] dispatch_packet[DISPATCH];
    logic [WINDOWS-1:0] selected_window;
    logic [WINDOW_SIZE-1:0] cut_offsets;
    for(genvar n=0;n<SLOTS;n++) begin : G_FIELDS
        assign status_fields[n*STATUS_W+:STATUS_W]={ins[n].valid,ins[n].killed,ins[n].started,ins[n].outstanding,
            ins[n].done,ins[n].fault,ins[n].wrong,ins[n].control,ins[n].writes,ins[n].memory_op,
            ins[n].store,ins[n].csr,ins[n].irrevocable,ins[n].generation};
        assign result_fields[n*RESULT_INFO_W+:RESULT_INFO_W]={ins[n].pc,ins[n].predicted,ins[n].new_phy,
            ins[n].packet[PC_W+TW+FW+XW+:UOP_W]};
        assign packet_fields[n*EX_W+:EX_W]=ins[n].packet;
    end
    for(genvar r=0;r<RESULTS;r++) begin : G_RESULT_READ
        assign read_token[r]=i_result_token[r*TW+:TW];
        oryukdo_gen3_banked_read #(.BANKS(WINDOWS),.ROWS(WINDOW_SIZE),.WIDTH(RESULT_INFO_W)) U_INFO (
            .i_data(result_fields),.i_slot(i_result_token[r*TW+:SW]),.o_data(result_info[r]));
    end
    for(genvar r=0;r<EX_LANES;r++) begin : G_RS_READ
        assign read_token[RS_PORT+r]=i_rs_data[r*EX_W+PC_W+:TW];
        assign read_token[CANCEL_PORT+r]=i_cancel_token[r*TW+:TW];
    end
    for(genvar a=0;a<AGU_LANES;a++) assign read_token[AGU_PORT+a]=i_agu_token[a*TW+:TW];
    assign read_token[SERIAL_PORT]=i_serial_token;
    for(genvar r=0;r<READ_PORTS;r++) begin : G_STATUS_READ
        oryukdo_gen3_banked_read #(.BANKS(WINDOWS),.ROWS(WINDOW_SIZE),.WIDTH(STATUS_W)) U_STATUS (
            .i_data(status_fields),.i_slot(read_token[r][SW-1:0]),.o_data(read_status[r]));
        assign token_live[r]=int'(read_token[r][SW-1:0])<SLOTS && read_status[r].valid &&
            read_status[r].generation==read_token[r][SW+:GEN_W];
    end
    for(genvar l=0;l<DISPATCH;l++) begin : G_DISPATCH_READ
        assign dispatch_slot[l]=(l<int'(dispatch_pending)) ? int'(dispatch_queue[queue_index(int'(dispatch_read),l)]) : -1;
        oryukdo_gen3_banked_read #(.BANKS(WINDOWS),.ROWS(WINDOW_SIZE),.WIDTH(EX_W)) U_PACKET (
            .i_data(packet_fields),.i_slot(SW'(dispatch_slot[l])),.o_data(dispatch_packet[l]));
    end
    function automatic logic event_drops(input integer slot);
        if(slot<0 || slot>=SLOTS) return 0;
        return younger_windows[slot/WINDOW_SIZE] ||
            (selected_window[slot/WINDOW_SIZE] && cut_offsets[slot%WINDOW_SIZE]);
    endfunction
    // Sparse reverse traversal visits only allocated prefixes. The same walk
    // restores Rename history and prepends unstarted survivors for replay.
    integer undo_first, undo_previous;
    integer undo_start_tree[2*EVENT_LEAVES], undo_previous_tree[2*EVENT_LEAVES];
    always_comb begin
        undo_start_tree[0]=-1; undo_previous_tree[0]=-1;
        for(int w=0;w<EVENT_LEAVES;w++) begin
            undo_start_tree[EVENT_LEAVES+w]=-1; undo_previous_tree[EVENT_LEAVES+w]=-1;
            if(w<WINDOWS) begin
                automatic int age=(w>=head)?w-head:w+WINDOWS-head;
                automatic int last=age*WINDOW_SIZE+used[w]-1;
                if(active[w] && used[w]>0) begin
                    undo_start_tree[EVENT_LEAVES+w]=last;
                    if(last<undo_cursor) undo_previous_tree[EVENT_LEAVES+w]=last;
                end
            end
        end
        for(int n=EVENT_LEAVES-1;n>0;n--) begin
            undo_start_tree[n]=(undo_start_tree[2*n]>undo_start_tree[2*n+1])?undo_start_tree[2*n]:undo_start_tree[2*n+1];
            undo_previous_tree[n]=(undo_previous_tree[2*n]>undo_previous_tree[2*n+1])?undo_previous_tree[2*n]:undo_previous_tree[2*n+1];
        end
        undo_first=undo_start_tree[1];
        undo_previous=(undo_cursor>0 && undo_cursor%WINDOW_SIZE!=0)?undo_cursor-1:undo_previous_tree[1];
    end
    assign o_backend_reset_n=reset_n && (state==RUN || state==RELEASE) && !recovery_wait;
    assign o_recovering=recovery_wait || state==CLEAN || state==UNDO || state==RESTART;
    always_comb begin
        prediction_lane=-1; prediction_pc='0;
        for(int l=0;l<DECODE;l++) if(prediction_lane<0 && i_decode_valid[l] && i_decode_control[l]) begin
            prediction_lane=l; prediction_pc=i_decode_pc[l*PC_W+:PC_W];
        end
    end
    assign o_predict_pc=prediction_pc;
    assign o_predict_epoch=o_fetch_epoch;
    assign o_predict_valid=reset_n && (state==RUN || state==RELEASE) && !recovery_wait && !event_valid && !trap_pending && !csr_barrier &&
        prediction_lane>=0 && !pred_wait && !pred_have && i_decode_epoch==o_fetch_epoch;
    assign o_mem_reserve=i_decode_valid & i_decode_memory & ~i_decode_fault;
    assign o_prediction_ready=1;
    assign o_result_ready={RESULTS{reset_n}};
    assign o_ex_data=i_rs_data;
    assign o_wb_data=i_result_data;
    for(genvar l=0;l<DECODE;l++) assign write_rd[l]=i_decode_write[l] && i_decode_rd[l*AW+:AW]!=0;
    oryukdo_gen3_rename #(.ARCH(ARCH),.PHY(PHY),.RESULTS(RESULTS),.LANES(DECODE),.RETURNS(RETURNS)) U_NEL (
        .clk(clk),.reset_n(reset_n),.i_rd(i_decode_rd),.i_rs1(i_decode_rs1),.i_rs2(i_decode_rs2),
        .i_valid(i_decode_valid),.i_write(write_rd),.i_allocate(admit),.o_available(rename_available),.o_new(new_phy),.o_old(old_phy),
        .o_rs1(rs1_phy),.o_rs2(rs2_phy),.o_ready(o_phy_ready),.i_done(o_wb_valid),.i_done_phy(o_wb_phy),
        .i_undo(undo_valid),.i_undo_arch(undo_arch),.i_undo_old(undo_old),.i_undo_new(undo_new),
        .i_free_old(free_valid),.i_old_phy(free_old));

    // Validate completions once; decode the existing flat slot into its FDU
    // and offset. For power-of-two WINDOW_SIZE this is just a bit split.
    for(genvar r=0;r<RESULTS;r++) begin : G_TERMINAL
        wire [RESULTS-1:0] duplicate_before;
        for(genvar p=0;p<RESULTS;p++) assign duplicate_before[p]=(p<r) && i_result_valid[p] &&
            i_result_token[p*TW+:TW]==i_result_token[r*TW+:TW];
        assign terminal[r]=i_result_valid[r] && token_live[r] && read_status[r].started &&
            !read_status[r].done && !(|duplicate_before);
    end
    always_comb begin
        for(int w=0;w<WINDOWS;w++) begin
            window_candidate[w]=window_event[w];
            window_candidate[w].flow=FW'(w);
            if(!active[w]) window_candidate[w].valid=0;
            for(int r=0;r<RESULTS;r++) begin
                automatic int s=int'(i_result_token[r*TW +: SW]);
                if(terminal[r] && s/WINDOW_SIZE==w) begin
                    if(!read_status[r].killed && (i_result_fault[r] ||
                        (read_status[r].control && i_result_next[r*PC_W +: PC_W]!=result_info[r].predicted)) &&
                        (!window_candidate[w].valid || s%WINDOW_SIZE<int'(window_candidate[w].offset))) begin
                        window_candidate[w]='{valid:1'b1,fault:i_result_fault[r],flow:FW'(w),offset:OW'(s%WINDOW_SIZE),
                            next_pc:i_result_next[r*PC_W+:PC_W],tval:i_result_tval[r*PC_W+:PC_W],cause:i_result_cause[r*5+:5]};
                    end
                end
            end
        end
        // Balanced inter-window arbitration: ceil(log2(WINDOWS)) comparisons.
        // All unresolved earlier branches need not finish before redirecting.
        event_tree[0]='0;
        for(int w=0;w<EVENT_LEAVES;w++) begin
            event_tree[EVENT_LEAVES+w]='0;
            if(w<WINDOWS) event_tree[EVENT_LEAVES+w]=window_candidate[w];
        end
        for(int n=EVENT_LEAVES-1;n>0;n--) begin
            if(event_tree[2*n].valid && (!event_tree[2*n+1].valid ||
                older_window(int'(event_tree[2*n].flow),int'(event_tree[2*n+1].flow))))
                event_tree[n]=event_tree[2*n];
            else event_tree[n]=event_tree[2*n+1];
        end
    end
    always_comb begin
        event_interrupt=0; any_irrevocable=0;
        for(int s=0;s<SLOTS;s++) if(ins[s].valid && ins[s].irrevocable) any_irrevocable=1;
        event_valid=event_tree[1].valid;
        event_window=int'(event_tree[1].flow); event_offset=int'(event_tree[1].offset);
        event_fault=event_tree[1].fault; event_next=event_tree[1].next_pc;
        event_tval=event_tree[1].tval; event_cause=event_tree[1].cause;
        // RUN windows contain a contiguous live prefix starting at offset 0.
        // Interrupts select its first FDU, not an instruction-wide scan.
        interrupt_window=-1;
        for(int w=0;w<WINDOWS;w++) if(active[w] && used[w]!=0 &&
            (interrupt_window<0 || older_window(w,interrupt_window))) interrupt_window=w;
        if(!event_valid && state==RUN && interrupt_pending && !trap_pending && !any_irrevocable && !i_serial_valid && interrupt_window>=0) begin
            event_valid=1; event_interrupt=1; event_window=interrupt_window; event_offset=0;
            event_fault=1; event_next='0; event_tval='0; event_cause=interrupt_cause;
        end
        event_slot=event_window*WINDOW_SIZE+event_offset;
        // Results arriving during RESTART are saved in window_event and
        // arbitrated on the next RUN cycle; they must not be lost.
        if(state==BOOT || state==RESTART) event_valid=0;
        event_kill='0; younger_windows='0; selected_window='0; cut_offsets='0;
        for(int n=0;n<WINDOW_SIZE;n++) cut_offsets[n]=n>event_offset || (event_fault && n==event_offset);
        for(int w=0;w<WINDOWS;w++) begin
            younger_windows[w]=event_valid && older_window(event_window,w);
            selected_window[w]=event_valid && w==event_window;
            for(int n=0;n<WINDOW_SIZE;n++)
                event_kill[w*WINDOW_SIZE+n]=ins[w*WINDOW_SIZE+n].valid &&
                    (younger_windows[w] || (selected_window[w] && cut_offsets[n]));
        end
    end
    // A selected event consumes its FDU record and invalidates all younger
    // event records. No older record can remain: the arbiter selected oldest.
    // Decode faults enter the FDU record directly at admission.
    always_ff @(posedge clk or negedge reset_n) begin
        if(!reset_n) begin
            for(int w=0;w<WINDOWS;w++) window_event[w]<='0;
        end else begin
            for(int w=0;w<WINDOWS;w++) begin
                window_event[w]<=window_candidate[w];
                if(event_valid) window_event[w].valid<=0;
            end
            for(int l=0;l<DECODE;l++) if(admit[l] && i_decode_fault[l])
                window_event[allocation_flow[l]]<='{valid:1'b1,fault:1'b1,flow:FW'(allocation_flow[l]),
                    offset:OW'(allocation_slot[l]%WINDOW_SIZE),next_pc:'0,
                    tval:i_decode_tval[l*PC_W+:PC_W],cause:i_decode_cause[l*5+:5]};
        end
    end
    always_comb begin
        o_kill=event_kill; all_empty=1; outstanding_killed=0;
        for(int s=0;s<SLOTS;s++) begin
            o_kill[s]|=ins[s].valid && ins[s].killed;
            if(ins[s].valid && !ins[s].killed) all_empty=0;
            if(ins[s].valid && o_kill[s] && ins[s].outstanding) outstanding_killed=1;
        end
        accepted='0; o_wb_valid='0; o_wb_phy='0; o_wb_uop='0;
        o_predict_update_valid=0; o_predict_update_pc='0; o_predict_update_next='0;
        for(int r=0;r<RESULTS;r++) begin
            automatic int s=int'(i_result_token[r*TW +: SW]);
            if(terminal[r] && !read_status[r].killed && !event_drops(s)) begin
                accepted[r]=1;
                o_wb_phy[r*PW +: PW]=result_info[r].new_phy;
                o_wb_uop[r*UOP_W +: UOP_W]=result_info[r].uop;
                o_wb_valid[r]=read_status[r].writes && !i_result_fault[r];
            end
        end
        // Training also arbitrates result ports directly by FDU age.
        training_window=-1; training_offset='0;
        for(int r=0;r<RESULTS;r++) begin
            automatic int s=int'(i_result_token[r*TW +: SW]);
            if(accepted[r] && !i_result_fault[r]) begin
                if(read_status[r].control && (training_window<0 || older_window(s/WINDOW_SIZE,training_window) ||
                    (s/WINDOW_SIZE==training_window && s%WINDOW_SIZE<int'(training_offset)))) begin
                    training_window=s/WINDOW_SIZE; training_offset=OW'(s%WINDOW_SIZE);
                    o_predict_update_valid=1; o_predict_update_pc=result_info[r].pc;
                    o_predict_update_next=i_result_next[r*PC_W+:PC_W];
                end
            end
        end
    end
    always_comb begin
        // Accept only a program-order prefix. Capacity boundaries may be
        // crossed inside a bundle; control/CSR/fault terminates the prefix.
        next_tail=tail; next_active=active; next_closed=closed;
        for(int w=0;w<WINDOWS;w++) next_used[w]=used[w];
        admission_next_pc=o_fetch_pc;
        admission_open=reset_n && (state==RUN || state==RELEASE) && !recovery_wait && !event_valid &&
            !trap_pending && !interrupt_pending && !i_interrupt && !csr_barrier && i_decode_epoch==o_fetch_epoch;
        o_decode_ready='0; admit='0; o_mem_allocate='0; o_mem_store=i_decode_store; o_mem_token='0;
        for(int l=0;l<DECODE;l++) begin
            allocation_slot[l]=next_tail*WINDOW_SIZE+(next_active[next_tail] ? next_used[next_tail] : 0);
            allocation_flow[l]=next_tail;
            if(admission_open && i_decode_valid[l] && i_decode_csr[l] && next_active[next_tail] && !next_closed[next_tail] && next_used[next_tail]!=0) begin
                next_closed[next_tail]=1; next_tail=next_window(next_tail); admission_open=0;
            end
            o_decode_ready[l]=admission_open && i_decode_valid[l] && rename_available[l] &&
                (!o_mem_reserve[l] || i_mem_allocate_ready[l]) &&
                (!next_active[next_tail] || (!next_closed[next_tail] && next_used[next_tail]<WINDOW_SIZE)) &&
                (!i_decode_control[l] || (pred_have && i_decode_pc[l*PC_W+:PC_W]==prediction_pc)) &&
                i_decode_pc[l*PC_W+:PC_W]==admission_next_pc;
            admit[l]=o_decode_ready[l] && i_decode_valid[l];
            if(allocation_slot[l]<SLOTS) o_mem_token[l*TW+:TW]={ins[allocation_slot[l]].generation+GEN_W'(1),SW'(allocation_slot[l])};
            o_mem_allocate[l]=admit[l] && o_mem_reserve[l];
            if(admit[l]) begin
                next_used[next_tail]=next_active[next_tail] ? next_used[next_tail]+1 : 1;
                next_active[next_tail]=1;
                admission_next_pc=i_decode_control[l] ? prediction : i_decode_pc[l*PC_W+:PC_W]+PC_W'(PC_STEP);
                if(i_decode_control[l] || i_decode_csr[l] || i_decode_end[l] || i_decode_fault[l] || next_used[next_tail]==WINDOW_SIZE) begin
                    next_closed[next_tail]=1; next_tail=next_window(next_tail);
                end else next_closed[next_tail]=0;
                if(i_decode_control[l] || i_decode_csr[l] || i_decode_fault[l]) admission_open=0;
            end else admission_open=0;
        end
        // A partially admitted window can drain without future input.
        if(!( |admit) && (state==RUN || state==RELEASE) && !recovery_wait && !event_valid && next_active[next_tail] && !next_closed[next_tail]) begin
            next_closed[next_tail]=1; next_tail=next_window(next_tail);
        end
        // Safe prefix: all earlier windows confirmed, all earlier operations
        // in this window completed. It does not depend on the serial result.
        o_safe='0; prefix_done=state==RUN && !event_valid && active[head];
        for(int n=0;n<WINDOW_SIZE;n++) begin
            automatic int s=head*WINDOW_SIZE+n;
            if(ins[s].valid && !ins[s].killed) begin
                o_safe[s]=prefix_done;
                prefix_done&=ins[s].done && !ins[s].fault && !ins[s].wrong;
            end
        end
        o_rs_get='0; o_ex_valid='0; o_ex_token='0; o_ex_memory='0; o_ex_store='0; o_ex_csr='0;
        for(int r=0;r<EX_LANES;r++) begin
            automatic logic [TW-1:0] t=i_rs_data[r*EX_W+PC_W +: TW];
            automatic int s=int'(t[SW-1:0]);
            o_ex_token[r*TW +: TW]=t;
            if(i_rs_valid[r] && o_backend_reset_n && !event_valid) begin
                if(!token_live[RS_PORT+r] || read_status[RS_PORT+r].killed || read_status[RS_PORT+r].started || read_status[RS_PORT+r].done) o_rs_get[r]=1;
                else begin
                    o_ex_memory[r]=read_status[RS_PORT+r].memory_op; o_ex_store[r]=read_status[RS_PORT+r].store; o_ex_csr[r]=read_status[RS_PORT+r].csr;
                    o_ex_valid[r]=!read_status[RS_PORT+r].csr || (o_safe[s] && i_mem_confirmed_empty);
                    o_rs_get[r]=o_ex_valid[r] && i_ex_ready[r];
                end
            end
        end
        o_agu_live='0; o_agu_drop='0;
        for(int a=0;a<AGU_LANES;a++) if(token_live[AGU_PORT+a]) begin
            o_agu_live[a]=read_status[AGU_PORT+a].memory_op && read_status[AGU_PORT+a].outstanding && !(read_status[AGU_PORT+a].killed || event_drops(int'(i_agu_token[a*TW+:SW])));
            o_agu_drop[a]=read_status[AGU_PORT+a].memory_op && read_status[AGU_PORT+a].outstanding && (read_status[AGU_PORT+a].killed || event_drops(int'(i_agu_token[a*TW+:SW])));
        end
        o_confirm='0; o_window_confirm=0; o_confirm_window=FW'(head);
        window_done=active[head] && closed[head] && used[head]>0;
        for(int n=0;n<WINDOW_SIZE;n++) begin
            automatic int s=head*WINDOW_SIZE+n;
            if(n<used[head]) window_done &= ins[s].valid && !ins[s].killed && ins[s].done && !ins[s].fault && !ins[s].wrong;
        end
        if(state==RUN && !event_valid && window_done) begin
            o_window_confirm=1;
            for(int n=0;n<WINDOW_SIZE;n++) if(n<used[head]) o_confirm[head*WINDOW_SIZE+n]=1;
        end else if(state==RUN && !event_valid && i_serial_valid && token_live[SERIAL_PORT] && o_safe[i_serial_token[SW-1:0]]) begin
            // A dynamically discovered MMIO load establishes a safe prefix.
            // Publish older stores so the memory service can serialize the
            // side-effecting read; the read itself remains exception-capable.
            for(int n=0;n<WINDOW_SIZE;n++) if(head*WINDOW_SIZE+n<int'(i_serial_token[SW-1:0]))
                o_confirm[head*WINDOW_SIZE+n]=ins[head*WINDOW_SIZE+n].valid;
        end
        undo_slot=undo_cursor>=0 ? (head*WINDOW_SIZE+undo_cursor)%SLOTS : 0;
        undo_valid=state==UNDO && !event_valid && undo_cursor>=0 && ins[undo_slot].valid &&
            ins[undo_slot].killed && !ins[undo_slot].undone && ins[undo_slot].writes;
        undo_arch='0; undo_old='0; undo_new='0;
        if(undo_cursor>=0) begin undo_arch=ins[undo_slot].arch; undo_old=ins[undo_slot].old_phy; undo_new=ins[undo_slot].new_phy; end
        free_valid='0; free_old='0;
        for(int r=0;r<RETURNS;r++) if(state==RELEASE && release_index+r<used[head]) begin
            free_valid[r]=ins[head*WINDOW_SIZE+release_index+r].writes;
            free_old[r*PW+:PW]=ins[head*WINDOW_SIZE+release_index+r].old_phy;
        end
    end
    // Select only the FIFO head lanes, never search all instruction slots.
    // A blocked lane holds all following lanes, so accepted entries are a prefix.
    always_comb begin
        dispatch_push=0;
        for(int l=0;l<DECODE;l++) if(admit[l] && !i_decode_fault[l]) dispatch_push++;
        o_dispatch_valid='0; o_dispatch_data='0; dispatch_pop=0;
        dispatch_open=o_backend_reset_n && !event_valid;
        for(int l=0;l<DISPATCH;l++) begin
            if(l<int'(dispatch_pending) && dispatch_open) begin
                o_dispatch_valid[l]=1;
                o_dispatch_data[l*(EX_W+2)+:(EX_W+2)]={
                    o_phy_ready[dispatch_packet[l][EX_W-PW+:PW]],
                    o_phy_ready[dispatch_packet[l][EX_W-2*PW+:PW]],dispatch_packet[l]};
                if(i_dispatch_ready[l]) dispatch_pop++;
                else dispatch_open=0;
            end
        end
    end
    always_ff @(posedge clk or negedge reset_n) begin
        if(!reset_n) begin
            dispatch_read<='0; dispatch_write<='0; dispatch_pending<='0;
        end else if(event_valid) begin
            // Backend reset discards its queued work. Rebuild survivors below.
            dispatch_read<='0; dispatch_write<='0; dispatch_pending<='0;
        end else if(state==UNDO) begin
            // The existing youngest-to-oldest undo walk prepends survivors.
            // Previously queued but unstarted work must be dispatched again.
            if(undo_cursor>=0 && ins[undo_slot].valid && !ins[undo_slot].killed &&
                !ins[undo_slot].started && !ins[undo_slot].done && !ins[undo_slot].fault) begin
                dispatch_read<=SW'(dispatch_read==0 ? SLOTS-1 : int'(dispatch_read)-1);
                dispatch_queue[dispatch_read==0 ? SLOTS-1 : int'(dispatch_read)-1]<=SW'(undo_slot);
                dispatch_pending<=dispatch_pending+1'b1;
            end
        end else if(o_backend_reset_n) begin
            // Admission is a prefix and a decode fault terminates it, so the
            // non-fault lane index is also its enqueue offset.
            for(int l=0;l<DECODE;l++) if(admit[l] && !i_decode_fault[l])
                dispatch_queue[queue_index(int'(dispatch_write),l)]<=SW'(allocation_slot[l]);
            dispatch_write<=SW'(queue_index(int'(dispatch_write),dispatch_push));
            dispatch_read<=SW'(queue_index(int'(dispatch_read),dispatch_pop));
            dispatch_pending<=DQ_CW'(int'(dispatch_pending)+dispatch_push-dispatch_pop);
        end
    end
    always_ff @(posedge clk or negedge reset_n) begin
        if(!reset_n) begin
            state<=BOOT; head<=0; tail<=0; active<='0; closed<='0;
            recovery_wait<=0; release_index<=0; undo_cursor<=SLOTS-1; pred_wait<=0; pred_have<=0; prediction<='0; csr_barrier<=0;
            trap_pending<=0; interrupt_pending<=0; interrupt_cause<='0;
            boundary_slot<=0; boundary_fault<=0; boundary_interrupt<=0; boundary_pc<='0; boundary_next<='0; boundary_tval<='0; boundary_cause<='0;
            o_fetch_pc<='0; o_fetch_epoch<='0; o_redirect<=0; o_redirect_pc<='0;
            o_trap<=0; o_trap_interrupt<=0; o_trap_pc<='0; o_trap_tval<='0; o_trap_cause<='0;
            for(int w=0;w<WINDOWS;w++) used[w]<=0;
            for(int s=0;s<SLOTS;s++) ins[s]<='0;
        end else begin
            o_redirect<=0; o_trap<=0;
            if(i_interrupt) begin interrupt_pending<=1; interrupt_cause<=i_interrupt_cause; end
            if(o_predict_valid && i_predict_ready) pred_wait<=1;
            if(i_prediction_valid && (pred_wait || (o_predict_valid && i_predict_ready)) && i_prediction_epoch==o_fetch_epoch && i_prediction_pc==prediction_pc) begin
                pred_wait<=0; pred_have<=1; prediction<=i_prediction_next;
            end
            for(int l=0;l<DISPATCH;l++) if(o_dispatch_valid[l] && i_dispatch_ready[l]) ins[dispatch_slot[l]].queued<=1;
            for(int r=0;r<EX_LANES;r++) begin
                if(o_ex_valid[r] && i_ex_ready[r]) begin
                    if(o_ex_csr[r]) ins[o_ex_token[r*TW +: SW]].irrevocable<=1;
                    ins[o_ex_token[r*TW +: SW]].started<=1; ins[o_ex_token[r*TW +: SW]].outstanding<=1;
                end
                if(i_cancel_valid[r] && token_live[CANCEL_PORT+r] && (read_status[CANCEL_PORT+r].killed || event_drops(int'(i_cancel_token[r*TW+:SW]))))
                    ins[i_cancel_token[r*TW +: SW]].outstanding<=0;
            end
            if(i_serial_valid && token_live[SERIAL_PORT] && o_safe[i_serial_token[SW-1:0]]) ins[i_serial_token[SW-1:0]].irrevocable<=1;
            for(int a=0;a<AGU_LANES;a++) if(i_agu_valid[a] && i_agu_ready[a] && (o_agu_live[a] || o_agu_drop[a])) ins[i_agu_token[a*TW+:SW]].outstanding<=0;
            for(int r=0;r<RESULTS;r++) if(terminal[r]) begin
                ins[i_result_token[r*TW +: SW]].outstanding<=0;
                if(accepted[r] || (!read_status[r].killed && i_result_fault[r])) begin
                    ins[i_result_token[r*TW +: SW]].done<=1;
                    ins[i_result_token[r*TW +: SW]].fault<=i_result_fault[r];
                    ins[i_result_token[r*TW +: SW]].wrong<=read_status[r].control &&
                        i_result_next[r*PC_W +: PC_W]!=result_info[r].predicted;
                end
            end
            if((state==RUN || state==RELEASE) && !recovery_wait && !event_valid) begin
                active<=next_active; closed<=next_closed; tail<=next_tail;
                for(int w=0;w<WINDOWS;w++) used[w]<=next_used[w];
                if(|admit) o_fetch_pc<=admission_next_pc;
                for(int l=0;l<DECODE;l++) if(admit[l]) begin
                    ins[allocation_slot[l]]<='{valid:1'b1,generation:ins[allocation_slot[l]].generation+GEN_W'(1),
                        writes:write_rd[l],arch:i_decode_rd[l*AW+:AW],old_phy:old_phy[l*PW+:PW],new_phy:new_phy[l*PW+:PW],
                        control:i_decode_control[l],memory_op:i_decode_memory[l],store:i_decode_store[l],csr:i_decode_csr[l],
                        pc:i_decode_pc[l*PC_W+:PC_W],predicted:(i_decode_control[l] ? prediction : i_decode_pc[l*PC_W+:PC_W]+PC_W'(PC_STEP)),
                        done:i_decode_fault[l],fault:i_decode_fault[l],
                        packet:{rs2_phy[l*PW+:PW],rs1_phy[l*PW+:PW],new_phy[l*PW+:PW],i_decode_imm[l*IMM_W+:IMM_W],
                            i_decode_uop[l*UOP_W+:UOP_W],i_decode_path[l*XW+:XW],FW'(allocation_flow[l]),
                            ins[allocation_slot[l]].generation+GEN_W'(1),SW'(allocation_slot[l]),i_decode_pc[l*PC_W+:PC_W]},default:'0};
                    if(i_decode_control[l]) pred_have<=0;
                    if(i_decode_csr[l]) csr_barrier<=1;
                end
            end
            case(state)
                BOOT: begin o_fetch_pc<=i_reset_pc; state<=RUN; end
                RUN: begin
                    if(!active[head] && !all_empty) head<=next_window(head);
                    if(o_window_confirm) begin state<=RELEASE; release_index<=0; end
                    if(trap_pending && all_empty) begin
                        o_trap<=1; o_trap_interrupt<=boundary_interrupt; o_trap_pc<=boundary_pc;
                        interrupt_pending<=0; o_trap_cause<=boundary_cause; o_trap_tval<=boundary_tval;
                        o_redirect<=1; o_redirect_pc<=i_trap_vector; o_fetch_pc<=i_trap_vector; o_fetch_epoch<=o_fetch_epoch+1'b1;
                        trap_pending<=0; pred_wait<=0; pred_have<=0; csr_barrier<=0; head<=tail;
                    end else if(interrupt_pending && all_empty && !trap_pending) begin
                        o_trap<=1; o_trap_interrupt<=1; o_trap_pc<=o_fetch_pc; o_trap_cause<=interrupt_cause; o_trap_tval<='0;
                        o_redirect<=1; o_redirect_pc<=i_trap_vector; o_fetch_pc<=i_trap_vector; o_fetch_epoch<=o_fetch_epoch+1'b1;
                        interrupt_pending<=0; pred_wait<=0; pred_have<=0; tail<=head;
                    end
                end
                RELEASE: begin
                    if(release_index<used[head]) begin
                        for(int r=0;r<RETURNS;r++) if(release_index+r<used[head]) begin
                            ins[head*WINDOW_SIZE+release_index+r].valid<=0;
                            if(ins[head*WINDOW_SIZE+release_index+r].csr) begin
                                csr_barrier<=0; o_fetch_epoch<=o_fetch_epoch+1'b1; pred_have<=0; pred_wait<=0;
                            end
                        end
                        release_index<=release_index+RETURNS;
                    end else begin
                        active[head]<=0; closed[head]<=0; used[head]<=0; head<=next_window(head); state<=(recovery_wait || event_valid) ? CLEAN : RUN;
                    end
                end
                CLEAN: if(!outstanding_killed && i_mem_kill_drained) begin undo_cursor<=undo_first; state<=UNDO; end
                UNDO: begin
                    if(undo_cursor>=0) begin
                        if(ins[undo_slot].valid && ins[undo_slot].killed) ins[undo_slot].undone<=1;
                        undo_cursor<=undo_previous;
                    end else state<=RESTART;
                end
                RESTART: begin
                    for(int s=0;s<SLOTS;s++) begin
                        if(ins[s].killed) ins[s].valid<=0;
                        else if(ins[s].valid && !ins[s].started && !ins[s].done) ins[s].queued<=0;
                    end
                    for(int w=0;w<WINDOWS;w++) begin
                        automatic int remaining=0;
                        for(int n=0;n<WINDOW_SIZE;n++) if(ins[w*WINDOW_SIZE+n].valid && !ins[w*WINDOW_SIZE+n].killed) remaining++;
                        used[w]<=remaining; active[w]<=remaining!=0; closed[w]<=remaining!=0;
                    end
                    tail<=boundary_fault && boundary_slot%WINDOW_SIZE==0 ? boundary_slot/WINDOW_SIZE : next_window(boundary_slot/WINDOW_SIZE);
                    csr_barrier<=0;
                    for(int s=0;s<SLOTS;s++) if(ins[s].valid && !ins[s].killed && ins[s].csr) csr_barrier<=1;
                    recovery_wait<=0; state<=RUN;
                end
                default: state<=BOOT;
            endcase
            if(event_valid) begin
                recovery_wait<=1;
                if(state!=RELEASE) state<=CLEAN;
                pred_wait<=0; pred_have<=0;
                boundary_slot<=event_slot; boundary_fault<=event_fault; boundary_interrupt<=event_interrupt;
                boundary_pc<=ins[event_slot].pc; boundary_next<=event_next; boundary_tval<=event_tval; boundary_cause<=event_cause;
                trap_pending<=event_fault;
                o_fetch_epoch<=o_fetch_epoch+1'b1;
                if(!event_fault) begin
                    o_redirect<=1; o_redirect_pc<=event_next; o_fetch_pc<=event_next;
                    ins[event_slot].wrong<=0;
                end
                for(int s=0;s<SLOTS;s++) if(event_kill[s]) ins[s].killed<=1;
            end
        end
    end
    // synthesis translate_off
    initial begin
        if(DECODE<1 || DISPATCH<1 || RETURNS<1 || AGU_LANES<1 || MEM_RESULTS<1 || EX_RESULTS<1 || WINDOWS<1 || WINDOW_SIZE<1 || PHY<=ARCH || ARCH<2 || PATHS<2) $fatal(1,"Invalid Gen3 dimensions");
    end
    always @(posedge clk) if(reset_n) begin
        for(int l=0;l<DECODE;l++) if(admit[l]) begin
            assert(allocation_slot[l]<SLOTS && !ins[allocation_slot[l]].valid);
            assert(int'(i_decode_path[l*XW+:XW])<PATHS);
            assert(!i_decode_store[l] || i_decode_memory[l]);
            assert(!(i_decode_csr[l] && i_decode_memory[l]));
            if(l>0) assert(admit[l-1]);
        end
        if(event_valid && !event_interrupt) begin
            assert(active[event_window] && ins[event_slot].valid && !ins[event_slot].killed);
            if(!event_fault) assert(ins[event_slot].control && event_offset==used[event_window]-1);
        end
        assert(int'(dispatch_pending)<=SLOTS);
        assert(int'(dispatch_read)<SLOTS && int'(dispatch_write)<SLOTS);
        assert(dispatch_pop<=int'(dispatch_pending));
        assert(int'(dispatch_pending)+dispatch_push-dispatch_pop<=SLOTS);
        for(int l=0;l<DISPATCH;l++) if(o_dispatch_valid[l]) begin
            assert(dispatch_slot[l]>=0 && dispatch_slot[l]<SLOTS);
            assert(ins[dispatch_slot[l]].valid && !ins[dispatch_slot[l]].killed &&
                !ins[dispatch_slot[l]].queued && !ins[dispatch_slot[l]].started &&
                !ins[dispatch_slot[l]].done && !ins[dispatch_slot[l]].fault);
            if(l>0) assert(o_dispatch_valid[l-1] && i_dispatch_ready[l-1]);
        end
        if(state==UNDO && undo_cursor>=0) assert(ins[undo_slot].valid);
        if(undo_valid) assert(!outstanding_killed && i_mem_kill_drained);
        if(o_window_confirm) assert(window_done && !event_valid);
    end
    // synthesis translate_on
endmodule
