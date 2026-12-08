  `timescale 1ns/1ps

// Real-top regression. Expected transactions originate ONLY from external
// input handshakes, never from DUT outputs. All monitors sample pre-NBA values.
module tb_axis_phase_datapath_regression;
    parameter int K = 2;
    localparam int DEPTH = 16, FIFO_DEPTH = 8, LATENCY = 16;
    localparam int CNT_W = $clog2(FIFO_DEPTH+1);
    localparam real PI = 3.14159265358979323846;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    logic sv = 0, sr, sl = 0, mv, mr = 0, ml;
    logic [63:0] sd = 0;
    logic signed [32:0] md;
    logic [CNT_W-1:0] reserved_count, fifo_count;

    axis_phase_datapath #(
        .RANGE_BINS(DEPTH), .IQ_W(16), .DATA_W(64), .PHASE_W(16),
        .UNWRAP_W(32), .K(K), .LATENCY(LATENCY),
        .FIFO_DEPTH(FIFO_DEPTH), .CNT_W(CNT_W)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .s_axis_tvalid(sv), .s_axis_tready(sr), .s_axis_tdata(sd), .s_axis_tlast(sl),
        .m_axis_tvalid(mv), .m_axis_tready(mr), .m_axis_tdata(md), .m_axis_tlast(ml),
        .dbg_reserved_count(reserved_count), .dbg_fifo_count(fifo_count)
    );

    typedef struct packed {logic last; logic [63:0] data;} stimulus_t;
    typedef struct packed {
        int frame_id, bin_id;
        logic last;
        logic previous_valid;
        logic [63:0] current_data, previous_data;
    } raw_t;
    typedef struct packed {
        int frame_id, bin_id;
        logic last;
        logic [63:0] current_data, previous_data;
        logic signed [32:0] xr, xi, yr, yi;
        logic signed [33:0] pr, pi;
        logic signed [15:0] phase;
        logic signed [31:0] unwrapped;
    } compute_t;
    typedef struct packed {
        int frame_id, bin_id;
        logic last;
        logic signed [32:0] data;
    } output_t;
    stimulus_t offered[$];
    raw_t raw_expected[$];
    compute_t compute_expected[$];
    output_t output_expected[$];
    logic [63:0] previous_frame[DEPTH], current_frame[DEPTH];
    logic signed [31:0] unwrapped_frame[DEPTH];
    int ref_frame = 0, ref_bin = 0, ref_raw = 0;
    logic signed [31:0] ref_acc = 0;
    int cycle = 0, errors = 0, epoch_errors = 0;
    int raw_out = 0, compute_pb = 0, top_out = 0, top_last = 0;
    int counts[10];
    int pushes = 0, top_stalls = 0, source_stalls = 0, max_credit = 0;
    int overlap = 0, wrap_up = 0, wrap_down = 0;
    bit held[11];
    logic [255:0] held_payload[11];
    string case_name = "smoke";
    int unsigned seed = 1, source_rng, sink_rng;
    bit trace = 0;
    // Used only by reset_valid. Do not include reset-time valid/ready levels
    // in the normal input/output scoreboards: reset aborts the AXIS contract.
    int reset_valid_first_bad = -1;
    int reset_valid_local_active = 0;
    int reset_valid_top_active = 0;
    int reset_valid_spatial_inputs = 0;

    function automatic string stage_name(input int s);
        case (s)
            0: return "X_IN"; 1: return "Y_IN";
            2: return "X_OUT"; 3: return "Y_OUT";
            4: return "POL_IN"; 5: return "CORDIC_IN";
            6: return "CORDIC_CORE"; 7: return "CORDIC_OUT";
            8: return "UNWRAP_CORE"; 9: return "UNWRAP_OUT";
            default: return "UNKNOWN";
        endcase
    endfunction

    task automatic fail(input string message);
        errors++;
        epoch_errors++;
        if (epoch_errors <= 24)
            $display("FAIL case=%s c=%0d %s", case_name, cycle, message);
    endtask

    // Local deterministic RNGs: source bubbles do not perturb the sink sequence.
    function automatic int unsigned next_random(input int unsigned value);
        value ^= value << 13;
        value ^= value >> 17;
        value ^= value << 5;
        return value;
    endfunction

    function automatic logic [63:0] sample(input int f, input int b);
        logic signed [15:0] xi, xq, yi, yq;
        real angle;
        angle = f * (2.7 + b * 0.83);
        xi = $rtoi((12000-b*71) * $cos(angle));
        xq = $rtoi((12000-b*71) * $sin(angle));
        yi = $rtoi((9000+b*53) * $cos(angle));
        yq = $rtoi((9000+b*53) * $sin(angle));
        if (case_name == "math_edges") begin
            case ((f*3+b)%8)
                0: begin xi=0; xq=0; yi=0; yq=0; end
                1: begin xi=-32768; xq=-32768; yi=-32768; yq=32767; end
                2: begin xi=32767; xq=-32768; yi=32767; yq=32767; end
                3: begin xi=1; xq=0; yi=0; yq=1; end
                4: begin xi=0; xq=-1; yi=-1; yq=0; end
                5: begin xi=-32768; xq=0; yi=0; yq=-32768; end
                6: begin xi=32767; xq=32767; yi=1; yq=-1; end
                7: begin xi=-1; xq=1; yi=32767; yq=-32768; end
            endcase
        end
        return {yq, yi, xq, xi};
    endfunction

    // Transaction-level fixed-point oracle, no clocks or DUT dependencies.
    // The published phase encoding/16-iteration rounding is part of this baseline.
    function automatic logic signed [15:0] reference_phase(
        input longint signed real_part, input longint signed imag_part);
        int angles[16] = '{8192,4836,2555,1297,651,326,163,81,41,20,10,5,3,1,1,0};
        longint signed x, y, old_x;
        logic signed [15:0] z;
        x = real_part * 65536;
        y = imag_part * 65536;
        z = 0;
        if (x < 0) begin x=-x; y=-y; z=-32768; end
        for (int i=0; i<16; i++) begin
            old_x = x;
            if (y > 0) begin
                x = x + (y >>> i); y = y - (old_x >>> i); z = z + angles[i];
            end else if (y < 0) begin
                x = x - (y >>> i); y = y + (old_x >>> i); z = z - angles[i];
            end
        end
        return z;
    endfunction

    task automatic accept_input;
        raw_t r;
        compute_t c;
        output_t o;
        stimulus_t intended;
        longint signed a,b,p,q,yr,yi;
        int delta;
        real ideal, distance;
        int index;
        index = raw_expected.size();
        if (index >= offered.size()) fail("unexpected external input fire");
        else begin
            intended = offered[index];
            if ({sl,sd} !== intended) fail("external input differs from offered transaction");
        end
        if (ref_bin >= DEPTH) $fatal(1,"driver exceeded history depth");
        r = {ref_frame,ref_bin,sl,(ref_frame != 0),sd,previous_frame[ref_bin]};
        raw_expected.push_back(r);
        if(trace) $display("RAW_PUSH c=%0d input_last=%b ref_last=%b packed=%h",cycle,sl,r.last,r);
        current_frame[ref_bin] = sd;
        if (r.previous_valid) begin
            c.frame_id = ref_frame; c.bin_id = ref_bin; c.last = sl;
            c.current_data = sd; c.previous_data = r.previous_data;
            a=$signed(sd[15:0]); b=$signed(sd[31:16]);
            p=$signed(r.previous_data[15:0]); q=$signed(r.previous_data[31:16]);
            c.xr=a*p+b*q; c.xi=b*p-a*q;
            a=$signed(sd[47:32]); b=$signed(sd[63:48]);
            p=$signed(r.previous_data[47:32]); q=$signed(r.previous_data[63:48]);
            c.yr=a*p+b*q; c.yi=b*p-a*q;
            // Widen BEFORE addition; do not inherit SV narrow-expression overflow.
            a=c.xr; b=c.xi; yr=c.yr; yi=c.yi;
            c.pr=a+yr; c.pi=b+yi;
            c.phase=reference_phase(a+yr,b+yi);
            // Independent floating-point cross-check on the bit-exact oracle.
            if (c.pr != 0 || c.pi != 0) begin
                ideal=$atan2(real'($signed(c.pi)),real'($signed(c.pr)))*32768.0/PI;
                distance=$signed(c.phase)-ideal;
                if(distance>32768.0) distance-=65536.0;
                if(distance< -32768.0) distance+=65536.0;
                if(distance>8.0 || distance< -8.0) fail("CORDIC oracle disagrees with atan2 by >8 codes");
            end
            delta=$signed(c.phase)-ref_raw;
            if (ref_bin == 0) ref_acc=$signed(c.phase);
            else begin
                if(delta>32768) begin delta-=65536; wrap_down++; end
                else if(delta< -32768) begin delta+=65536; wrap_up++; end
                ref_acc=ref_acc+delta;
            end
            ref_raw=$signed(c.phase);
            c.unwrapped=ref_acc;
            unwrapped_frame[ref_bin]=ref_acc;
            compute_expected.push_back(c);
            if (ref_bin >= K) begin
                o.frame_id=ref_frame; o.bin_id=ref_bin; o.last=sl;
                a=ref_acc; b=unwrapped_frame[ref_bin-K];
                o.data=a-b;
                output_expected.push_back(o);
            end
        end
        if(sl) begin
            for(int j=0;j<DEPTH;j++) previous_frame[j]=current_frame[j];
            ref_frame++; ref_bin=0;
        end else ref_bin++;
    endtask

    task automatic check_stage(input int stage, input logic [255:0] actual);
        compute_t c;
        logic [255:0] expected;
        if (counts[stage] >= compute_expected.size()) begin
            fail($sformatf("%s extra transaction index=%0d",stage_name(stage),counts[stage]));
        end else begin
            c=compute_expected[counts[stage]];
            case(stage)
                0: expected={c.last,c.previous_data[31:0],c.current_data[31:0]};
                1: expected={c.last,c.previous_data[63:32],c.current_data[63:32]};
                2: expected={c.last,c.xr,c.xi};
                3: expected={c.last,c.yr,c.yi};
                4: expected={c.last,c.xr,c.xi,c.yr,c.yi};
                5: expected={c.last,c.pr,c.pi};
                6,7: expected={c.last,c.phase};
                8,9: expected={c.last,c.unwrapped};
                default: expected='x;
            endcase
            if(actual !== expected)
                fail($sformatf("%s index=%0d frame=%0d bin=%0d expected=%h actual=%h",
                    stage_name(stage),counts[stage],c.frame_id,c.bin_id,expected,actual));
            if(trace) $display("FIRE c=%0d stage=%s index=%0d frame=%0d bin=%0d payload=%h",
                cycle,stage_name(stage),counts[stage],c.frame_id,c.bin_id,actual);
        end
        counts[stage]++;
    endtask

    task automatic check_hold(input int id, input string name,
        input logic v, input logic r, input logic [255:0] payload);
        if ($isunknown({v,r})) fail({name," unknown valid/ready"});
        if (held[id] && (v !== 1'b1 || payload !== held_payload[id]))
            fail({name," changed valid/data/last while stalled"});
        held[id]=(v === 1'b1 && r === 1'b0);
        held_payload[id]=payload;
    endtask

    always @(posedge clk) begin : monitor
        raw_t r;
        output_t o;
        logic pf, xf, yf, xo, yo, polf;
        if (rst_n) begin
            cycle++;
            check_hold(0,"SOURCE",sv,sr,{sl,sd});
            check_hold(1,"PB",dut.pb_m_valid,dut.pb_m_ready,
                {dut.pb_m_last,dut.pb_m_prev_valid,dut.pb_m_data,dut.pb_m_prev_data});
            check_hold(2,"X",dut.x_conj_mvalid,dut.x_conj_mready,{dut.x_conj_mlast,dut.x_conj_real,dut.x_conj_imag});
            check_hold(3,"Y",dut.y_conj_mvalid,dut.y_conj_mready,{dut.y_conj_mlast,dut.y_conj_real,dut.y_conj_imag});
            check_hold(4,"POL",dut.pol_m_valid,dut.pol_m_ready,{dut.pol_m_last,dut.pol_m_real,dut.pol_m_imag});
            check_hold(5,"CORDIC",dut.cordic_m_valid,dut.cordic_m_ready,{dut.cordic_m_last,dut.cordic_m_phase});
            check_hold(6,"UNWRAP",dut.unwrap_m_tvalid,dut.unwrap_m_tready,{dut.unwrap_m_tlast,dut.unwrap_m_tdata});
            check_hold(7,"TOP",mv,mr,{ml,md});
            check_hold(8,"X_INPUT",dut.x_conj_svalid,dut.x_conj_sready,
                {dut.x_conj_slast,dut.prev_x_q,dut.prev_x_i,dut.cur_x_q,dut.cur_x_i});
            check_hold(9,"Y_INPUT",dut.y_conj_svalid,dut.y_conj_sready,
                {dut.y_conj_slast,dut.prev_y_q,dut.prev_y_i,dut.cur_y_q,dut.cur_y_i});
            check_hold(10,"JOIN",dut.pol_s_valid,dut.pol_s_ready,
                {dut.pol_s_last,dut.x_conj_real,dut.x_conj_imag,dut.y_conj_real,dut.y_conj_imag});
            if (sv && !sr) source_stalls++;
            if (mv && !mr) top_stalls++;
            if (sv && sr && mv && mr) overlap++;
            if (reserved_count > max_credit) max_credit=reserved_count;
            // Pre-edge accounting: no dependence on an assumed pipeline latency.
            if (reserved_count !== (counts[5]-counts[7])) fail("reserved credit conservation");
            if (fifo_count !== (pushes-counts[7])) fail("FIFO count conservation");
            if (reserved_count > FIFO_DEPTH || fifo_count > reserved_count) fail("credit capacity invariant");
            if (sv && sr) accept_input();

            pf=dut.pb_m_valid && dut.pb_m_ready && dut.pb_m_prev_valid;
            xf=dut.x_conj_svalid && dut.x_conj_sready;
            yf=dut.y_conj_svalid && dut.y_conj_sready;
            xo=dut.x_conj_mvalid && dut.x_conj_mready;
            yo=dut.y_conj_mvalid && dut.y_conj_mready;
            polf=dut.pol_s_valid && dut.pol_s_ready;
            if ({pf,xf} !== {xf,yf}) fail("fork fires not atomic");
            if ({xo,yo} !== {yo,polf}) fail("join fires not atomic");
            if (dut.pb_m_valid && dut.pb_m_ready) begin
                if(raw_out>=raw_expected.size()) fail("PB extra output");
                else begin
                    r=raw_expected[raw_out];
                    if ({dut.pb_m_last,dut.pb_m_prev_valid,dut.pb_m_data} !==
                        {r.last,r.previous_valid,r.current_data}) fail($sformatf(
                            "PB index=%0d expected last=%b prev=%b data=%h actual last=%b prev=%b data=%h",
                            raw_out,r.last,r.previous_valid,r.current_data,dut.pb_m_last,dut.pb_m_prev_valid,dut.pb_m_data));
                    if(r.previous_valid && dut.pb_m_prev_data !== r.previous_data) fail("PB previous data mismatch");
                end
                raw_out++;
            end
            if(pf) compute_pb++;
            if(xf) check_stage(0,{dut.x_conj_slast,dut.prev_x_q,dut.prev_x_i,dut.cur_x_q,dut.cur_x_i});
            if(yf) check_stage(1,{dut.y_conj_slast,dut.prev_y_q,dut.prev_y_i,dut.cur_y_q,dut.cur_y_i});
            if(xo) check_stage(2,{dut.x_conj_mlast,dut.x_conj_real,dut.x_conj_imag});
            if(yo) check_stage(3,{dut.y_conj_mlast,dut.y_conj_real,dut.y_conj_imag});
            if(polf) check_stage(4,{dut.pol_s_last,dut.x_conj_real,dut.x_conj_imag,dut.y_conj_real,dut.y_conj_imag});
            if(dut.pol_m_valid && dut.cordic_s_ready) check_stage(5,{dut.pol_m_last,dut.pol_m_real,dut.pol_m_imag});
            if(dut.u_cordic_atan2_axis.core_valid)
                check_stage(6,{dut.u_cordic_atan2_axis.core_last,dut.u_cordic_atan2_axis.core_phase});
            if(dut.u_cordic_atan2_axis.fifo_push) pushes++;
            if(dut.u_cordic_atan2_axis.core_valid && !dut.u_cordic_atan2_axis.fifo_push) fail("CORDIC result dropped at FIFO");
            if(dut.cordic_m_valid && dut.cordic_m_ready) check_stage(7,{dut.cordic_m_last,dut.cordic_m_phase});
            if(dut.u_phase_unwrap_axis.out_valid) begin
                check_stage(8,{dut.u_phase_unwrap_axis.out_last,dut.u_phase_unwrap_axis.phase_out});
                if (!dut.u_phase_unwrap_axis.stage_ready)
                    $display("DIAG c=%0d unwrap result index=%0d cannot enter wrapper; last=%b data=%0d",
                        cycle,counts[8]-1,dut.u_phase_unwrap_axis.out_last,$signed(dut.u_phase_unwrap_axis.phase_out));
            end
            if(dut.unwrap_m_tvalid && dut.unwrap_m_tready) check_stage(9,{dut.unwrap_m_tlast,dut.unwrap_m_tdata});
            if(mv && mr) begin
                if(top_out>=output_expected.size()) fail("TOP extra output");
                else begin
                    o=output_expected[top_out];
                    if({ml,md} !== {o.last,o.data}) fail($sformatf(
                        "TOP index=%0d frame=%0d bin=%0d expected=%0d/last=%b actual=%0d/last=%b",
                        top_out,o.frame_id,o.bin_id,$signed(o.data),o.last,$signed(md),ml));
                end
                if(trace) $display("FIRE c=%0d stage=TOP index=%0d data=%0d last=%b",cycle,top_out,$signed(md),ml);
                top_out++;
                if(ml) top_last++;
            end
            if(case_name=="reset_valid") begin
                // Use the number accepted BEFORE this edge. Including a
                // simultaneous input would mask a one-bin-early output.
                if(mv && mr && top_out==1) begin
                    $display("RESET_VALID_FIRST_OUTPUT c=%0d expected_frame=1 expected_bin=%0d spatial_inputs_before_edge=%0d data=%0d last=%b",
                        cycle,K,reset_valid_spatial_inputs,$signed(md),ml);
                    if(reset_valid_spatial_inputs != K+1)
                        fail("reset_valid: first spatial output is not aligned with accepted bin K");
                end
                if(dut.unwrap_m_tvalid && dut.unwrap_m_tready)
                    reset_valid_spatial_inputs++;
            end
        end
    end

    task automatic check_reset_valid_state(input int reset_edge, input string phase);
        string history;
        bit bad;
        history="";
        bad=(dut.u_spatial_diff.hist_count !== '0 || dut.u_spatial_diff.valid_reg !== 1'b0);
        for(int j=0;j<K;j++) begin
            history={history,$sformatf(" [%0d]=%0d",j,$signed(dut.u_spatial_diff.hist[j]))};
            if(dut.u_spatial_diff.hist[j] !== '0) bad=1;
        end
        $display("RESET_VALID_STATE edge=%0d phase=%s time=%0t rst_n=%b top_valid=%b top_ready=%b top_data=%h top_last=%b spatial_valid=%b spatial_ready=%b spatial_in_fire=%b hist_count=%0d valid_reg=%b hist=%s",
            reset_edge,phase,$time,rst_n,sv,sr,sd,sl,
            dut.u_spatial_diff.s_axis_tvalid,dut.u_spatial_diff.s_axis_tready,
            dut.u_spatial_diff.in_fire,dut.u_spatial_diff.hist_count,dut.u_spatial_diff.valid_reg,history);
        if(rst_n !== 1'b0) fail("reset_valid: reset unexpectedly inactive during check");
        if(bad) begin
            if(reset_valid_first_bad==-1) reset_valid_first_bad=reset_edge;
            fail($sformatf("reset_valid edge=%0d phase=%s: spatial reset state contaminated",reset_edge,phase));
        end
    endtask

    task automatic exercise_reset_valid;
        // Drive ONLY the real top input. No force/bypass of the unwrap->spatial
        // connection: its actual reset-time valid level is reported as coverage.
        @(negedge clk);
        rst_n=0; sv=1; sd=64'h1234_5678_1357_2468; sl=0; mr=1;
        #1;
        check_reset_valid_state(0,"assert_settled");
        for(int edge_id=1;edge_id<=8;edge_id++) begin
            @(posedge clk);
            if(sv===1'b1) reset_valid_top_active++;
            if(dut.u_spatial_diff.s_axis_tvalid===1'b1) reset_valid_local_active++;
            check_reset_valid_state(edge_id,"pre_NBA");
            #1;
            check_reset_valid_state(edge_id,"post_NBA");
            @(negedge clk);
            check_reset_valid_state(edge_id,"falling_edge");
        end
        // Withdraw valid while reset is still asserted. Observe a complete
        // additional rising edge before release; do not invoke reset_epoch
        // again, which could hide state corruption from this experiment.
        sv=0; sd=0; sl=0;
        @(posedge clk);
        #1;
        check_reset_valid_state(9,"valid_withdrawn");
        @(negedge clk);
        check_reset_valid_state(9,"before_release");
        rst_n=1;
        $display("RESET_VALID_SUMMARY top_valid_reset_edges=%0d spatial_valid_reset_edges=%0d first_bad_edge=%0d",
            reset_valid_top_active,reset_valid_local_active,reset_valid_first_bad);
        if(reset_valid_top_active!=8) fail("reset_valid stimulus coverage: top valid was not held for eight edges");
        if(reset_valid_local_active==0)
            $display("RESET_VALID_COVERAGE spatial_valid_during_reset=NOT_REACHED: upstream reset masks top valid; a PASS does not prove spatial reset gating is correct");
    endtask

    task automatic reset_epoch;
        @(negedge clk);
        rst_n=0; sv=0; sl=0; sd=0; mr=0;
        repeat(5) @(negedge clk);
        offered.delete(); raw_expected.delete(); compute_expected.delete(); output_expected.delete();
        foreach(previous_frame[i]) begin previous_frame[i]=0; current_frame[i]=0; unwrapped_frame[i]=0; end
        foreach(counts[i]) counts[i]=0;
        foreach(held[i]) begin held[i]=0; held_payload[i]=0; end
        cycle=0; ref_frame=0; ref_bin=0; ref_acc=0; ref_raw=0;
        raw_out=0; compute_pb=0; top_out=0; top_last=0; pushes=0;
        epoch_errors=0; top_stalls=0; source_stalls=0; max_credit=0; overlap=0;
        wrap_up=0; wrap_down=0;
        rst_n=1;
    endtask

    task automatic send_frames(input int frames, input int n_bins, input bit bubbles);
        stimulus_t item;
        for(int f=0;f<frames;f++) begin
            for(int b=0;b<n_bins;b++) begin
                @(negedge clk);
                if(bubbles) begin
                    source_rng=next_random(source_rng);
                    sv=0; sl=0;
                    repeat(source_rng%4) @(negedge clk);
                end
                item.data=sample(f,b); item.last=(b==n_bins-1);
                offered.push_back(item);
                sd=item.data; sl=item.last; sv=1;
                // Retain all source fields until a rising-edge handshake.
                do @(posedge clk); while(sr !== 1'b1);
            end
        end
        @(negedge clk); sv=0; sl=0; sd=0;
    endtask

    task automatic drain_and_check(input int frames, input int n_bins);
        int ideal_top, ideal_compute, wait_cycles;
        bit drained;
        mr=1;
        drained=0;
        for(wait_cycles=0;wait_cycles<1600;wait_cycles++) begin
            @(negedge clk);
            if(raw_out==raw_expected.size() && counts[9]==compute_expected.size() &&
                top_out==output_expected.size() && reserved_count==0 && !mv && !dut.unwrap_m_tvalid) begin
                drained=1; break;
            end
        end
        if(!drained) fail("drain timeout: missing transaction(s), or pipeline not empty");
        // Continue checking beyond the final TLAST: catch late/extra fires.
        repeat(64) @(negedge clk);
        ideal_compute=(frames-1)*n_bins;
        ideal_top=(frames-1)*((n_bins>K)? n_bins-K:0);
        if(raw_expected.size()!=frames*n_bins || offered.size()!=frames*n_bins) fail("external input count");
        if(raw_out!=frames*n_bins) fail("raw PB output count");
        if(compute_pb!=ideal_compute || compute_expected.size()!=ideal_compute) fail("PB warm-up/compute count");
        for(int s=0;s<10;s++)
            if(counts[s]!=ideal_compute) fail($sformatf("%s count expected=%0d actual=%0d",stage_name(s),ideal_compute,counts[s]));
        if(pushes!=ideal_compute) fail("CORDIC FIFO push count");
        if(output_expected.size()!=ideal_top || top_out!=ideal_top) fail($sformatf("TOP count expected=%0d actual=%0d",ideal_top,top_out));
        if(top_last!=((n_bins>K)?frames-1:0)) fail("TOP TLAST count");
        if(reserved_count!==0 || fifo_count!==0) fail("credit/FIFO not empty after drain");
        $display("COUNTS case=%s input=%0d PB=%0d compute=%0d cordic=%0d unwrap_core=%0d unwrap=%0d output=%0d expected_output=%0d last=%0d",
            case_name,raw_expected.size(),raw_out,compute_pb,counts[7],counts[8],counts[9],top_out,ideal_top,top_last);
        $display("STAGES X_IN=%0d Y_IN=%0d X_OUT=%0d Y_OUT=%0d POL_IN=%0d CORDIC_IN=%0d CORDIC_CORE=%0d FIFO_PUSH=%0d CORDIC_OUT=%0d UNWRAP_CORE=%0d UNWRAP_OUT=%0d",
            counts[0],counts[1],counts[2],counts[3],counts[4],counts[5],counts[6],pushes,counts[7],counts[8],counts[9]);
        $display("COVER case=%s source_stalls=%0d top_stalls=%0d max_credit=%0d overlap=%0d wrap_up=%0d wrap_down=%0d",
            case_name,source_stalls,top_stalls,max_credit,overlap,wrap_up,wrap_down);
    endtask

    initial begin : run_test
        int frames, n_bins;
        bit bubbles;
        if($value$plusargs("CASE=%s",case_name)) begin end
        if($value$plusargs("SEED=%d",seed)) begin end
        trace=$test$plusargs("TRACE");
        source_rng=seed^32'h13579bdf; sink_rng=seed^32'h2468ace1;
        if(source_rng==0) source_rng=1;
        if(sink_rng==0) sink_rng=2;
        $display("START case=%s seed=%0d K=%0d DEPTH=%0d FIFO=%0d LATENCY=%0d real_top=axis_phase_datapath",case_name,seed,K,DEPTH,FIFO_DEPTH,LATENCY);
        if(K<1 || K>5) $fatal(1,"regression supports K=1..5");
        reset_epoch();
        frames=2; n_bins=K+2; bubbles=0;
        case(case_name)
            "warmup": begin frames=1; n_bins=DEPTH; end
            "smoke": begin frames=2; n_bins=K+2; end
            "short_lt": n_bins=1;
            "short_eq": n_bins=K;
            "short_gt": n_bins=K+1;
            "continuous", "math_edges": begin frames=6; n_bins=DEPTH; end
            "bubbles": begin frames=6; n_bins=DEPTH; bubbles=1; end
            "stall": n_bins=K+6;
            "stall_last": begin n_bins=K+3; frames=3; end
            "random": begin frames=8; n_bins=DEPTH; bubbles=1; end
            "reset_pending": begin frames=2; n_bins=DEPTH; end
            "reset_valid": begin frames=2; n_bins=K+2; end
            default: $fatal(1,"unknown CASE=%s",case_name);
        endcase
        if(case_name=="reset_valid") begin
            exercise_reset_valid();
            send_frames(frames,n_bins,0);
        end else if(case_name=="reset_pending") begin
            // Fits within the pipeline while ready is low. Abort at first
            // top valid, before a blocked core result is discarded.
            send_frames(2,K+3,0);
            wait(mv===1'b1);
            $display("RESET_ABORT offered=%0d accepted=%0d pending_credit=%0d",offered.size(),raw_expected.size(),reserved_count);
            if(!mv || !dut.unwrap_m_tvalid) fail("reset test did not reach pending traffic");
            reset_epoch();
            mr=1;
            repeat(64) @(negedge clk);
            if(raw_out!=0 || top_out!=0 || counts[9]!=0) fail("stale transaction escaped reset");
            send_frames(frames,n_bins,0);
        end else if(case_name=="stall" || case_name=="stall_last") begin
            fork
                send_frames(frames,n_bins,0);
                begin
                    wait(mv===1'b1);
                    repeat(60) @(negedge clk);
                    mr=1;
                end
            join
        end else if(case_name=="random") begin
            fork
                send_frames(frames,n_bins,bubbles);
                begin
                    repeat(2400) begin
                        @(negedge clk);
                        sink_rng=next_random(sink_rng);
                        mr=(sink_rng%100)<60;
                    end
                    mr=1;
                end
            join
        end else begin
            mr=1; send_frames(frames,n_bins,bubbles);
        end
        drain_and_check(frames,n_bins);
        if(case_name=="stall" || case_name=="stall_last" || case_name=="random")
            if(top_stalls==0) fail("required output stall coverage missing");
        if(case_name=="continuous") begin
            if(max_credit!=FIFO_DEPTH || source_stalls==0) fail("required full-credit/input-stall coverage missing");
        end
        if(case_name=="math_edges" && (wrap_up==0 || wrap_down==0))
            fail("required bidirectional phase wrapping coverage missing");
        if(errors==0) $display("REGRESSION_RESULT case=%s seed=%0d PASS errors=0",case_name,seed);
        else begin
            $display("REGRESSION_RESULT case=%s seed=%0d FAIL errors=%0d",case_name,seed,errors);
            $fatal(1,"self-check failed");
        end
        $finish;
    end

    initial begin
        #2000000;
        $display("REGRESSION_RESULT case=%s seed=%0d FAIL watchdog",case_name,seed);
        $fatal(1,"global watchdog: driver or sink deadlocked");
    end
endmodule
