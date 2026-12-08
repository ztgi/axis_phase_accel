`timescale 1ns/1ps

// Temporary integration diagnostic.  This testbench counts only real
// valid/ready handshakes at every datapath boundary.  It does not model or
// check the numerical phase result; its purpose is transaction accounting.
module tb_axis_phase_datapath_debug;

    localparam int IQ_W       = 16;
    localparam int DATA_W     = 64;
    localparam int PHASE_W    = 16;
    localparam int UNWRAP_W   = 32;
    localparam int K          = 3;
    localparam int RANGE_BINS = 8;
    localparam int LATENCY    = 16;
    localparam int FIFO_DEPTH = 32;
    localparam int CNT_W      = 6;

    logic clk;
    logic rst_n;
    logic                     s_axis_tvalid;
    logic                     s_axis_tready;
    logic [DATA_W-1:0]        s_axis_tdata;
    logic                     s_axis_tlast;
    logic                     m_axis_tvalid;
    logic                     m_axis_tready;
    logic signed [UNWRAP_W:0] m_axis_tdata;
    logic                     m_axis_tlast;
    logic [CNT_W-1:0]         dbg_reserved_count;
    logic [CNT_W-1:0]         dbg_fifo_count;

    int cycle;
    int cnt_ext_in;
    int cnt_pb_raw_out;
    int cnt_pb_compute;
    int cnt_x_in;
    int cnt_y_in;
    int cnt_x_out;
    int cnt_y_out;
    int cnt_pol_in;
    int cnt_cordic_in;
    int cnt_cordic_core_out;
    int cnt_cordic_fifo_push;
    int cnt_cordic_out;
    int cnt_unwrap_core_out;
    int cnt_unwrap_out;
    int cnt_top_out;
    int cnt_top_last;
    int cnt_unwrap_last;
    int cnt_unwrap_core_last;
    string test_name;

    axis_phase_datapath_debug_dut #(
        .RANGE_BINS (RANGE_BINS),
        .IQ_W       (IQ_W),
        .LATENCY    (LATENCY),
        .PHASE_W    (PHASE_W),
        .FIFO_DEPTH (FIFO_DEPTH),
        .CNT_W      (CNT_W),
        .UNWRAP_W   (UNWRAP_W),
        .K          (K),
        .DATA_W     (DATA_W)
    ) dut (
        .clk                (clk),
        .rst_n              (rst_n),
        .s_axis_tvalid      (s_axis_tvalid),
        .s_axis_tready      (s_axis_tready),
        .s_axis_tdata       (s_axis_tdata),
        .s_axis_tlast       (s_axis_tlast),
        .m_axis_tvalid      (m_axis_tvalid),
        .m_axis_tready      (m_axis_tready),
        .m_axis_tdata       (m_axis_tdata),
        .m_axis_tlast       (m_axis_tlast),
        .dbg_reserved_count (dbg_reserved_count),
        .dbg_fifo_count     (dbg_fifo_count)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    function automatic [DATA_W-1:0] make_sample(input int frame_id,
                                                 input int bin_id);
        logic signed [IQ_W-1:0] xi;
        logic signed [IQ_W-1:0] xq;
        logic signed [IQ_W-1:0] yi;
        logic signed [IQ_W-1:0] yq;
    begin
        xi = 16'sd1000 + frame_id * 16'sd100 + bin_id * 16'sd7;
        xq = 16'sd100  + frame_id * 16'sd11  + bin_id * 16'sd3;
        yi = 16'sd900  + frame_id * 16'sd80   + bin_id * 16'sd5;
        yq = 16'sd70   + frame_id * 16'sd13   + bin_id * 16'sd2;
        make_sample = {yq, yi, xq, xi};
    end
    endfunction

    task automatic clear_counters;
    begin
        cycle                   = 0;
        cnt_ext_in              = 0;
        cnt_pb_raw_out          = 0;
        cnt_pb_compute          = 0;
        cnt_x_in                = 0;
        cnt_y_in                = 0;
        cnt_x_out               = 0;
        cnt_y_out               = 0;
        cnt_pol_in              = 0;
        cnt_cordic_in           = 0;
        cnt_cordic_core_out     = 0;
        cnt_cordic_fifo_push    = 0;
        cnt_cordic_out          = 0;
        cnt_unwrap_core_out     = 0;
        cnt_unwrap_out          = 0;
        cnt_top_out             = 0;
        cnt_top_last            = 0;
        cnt_unwrap_last         = 0;
        cnt_unwrap_core_last    = 0;
    end
    endtask

    task automatic reset_dut;
    begin
        @(negedge clk);
        rst_n         = 1'b0;
        s_axis_tvalid = 1'b0;
        s_axis_tdata  = '0;
        s_axis_tlast  = 1'b0;
        repeat (4) @(posedge clk);
        @(negedge clk);
        clear_counters();
        rst_n = 1'b1;
    end
    endtask

    task automatic send_frame(input int frame_id, input int n_bins);
        int b;
    begin
        for (b = 0; b < n_bins; b++) begin
            @(negedge clk);
            s_axis_tvalid = 1'b1;
            s_axis_tdata  = make_sample(frame_id, b);
            s_axis_tlast  = (b == n_bins-1);
            do @(posedge clk); while (!(s_axis_tvalid && s_axis_tready));
        end
        @(negedge clk);
        s_axis_tvalid = 1'b0;
        s_axis_tdata  = '0;
        s_axis_tlast  = 1'b0;
    end
    endtask

    task automatic print_summary(input int n_bins);
    begin
        $display("\nSUMMARY %s N=%0d K=%0d expected_compute=%0d expected_top=%0d",
                 test_name, n_bins, K, n_bins, (n_bins > K) ? n_bins-K : 0);
        $display("COUNTS ext_in=%0d pb_raw=%0d pb_compute=%0d x_in=%0d y_in=%0d x_out=%0d y_out=%0d pol_in=%0d",
                 cnt_ext_in, cnt_pb_raw_out, cnt_pb_compute,
                 cnt_x_in, cnt_y_in, cnt_x_out, cnt_y_out, cnt_pol_in);
        $display("COUNTS cordic_in=%0d core_out=%0d fifo_push=%0d cordic_out=%0d unwrap_core_out=%0d unwrap_out=%0d top_out=%0d",
                 cnt_cordic_in, cnt_cordic_core_out, cnt_cordic_fifo_push,
                 cnt_cordic_out, cnt_unwrap_core_out, cnt_unwrap_out,
                 cnt_top_out);
        $display("LASTS unwrap_core=%0d unwrap_out=%0d top_out=%0d reserved=%0d fifo=%0d",
                 cnt_unwrap_core_last, cnt_unwrap_last, cnt_top_last,
                 dbg_reserved_count, dbg_fifo_count);
    end
    endtask

    // Count edge-pre values: these are the transactions that actually fire on
    // this rising edge.  Never count a sustained valid without its ready.
    always @(posedge clk) begin
        if (!rst_n) begin
            // clear_counters is called immediately before reset release.
        end else begin
            cycle = cycle + 1;

            if (s_axis_tvalid && s_axis_tready) begin
                cnt_ext_in++;
                $display("EV %s c=%0d EXT_IN last=%0b data=%h",
                         test_name, cycle, s_axis_tlast, s_axis_tdata);
            end
            if (dut.pb_m_valid && dut.pb_m_ready) begin
                cnt_pb_raw_out++;
                if (dut.pb_m_prev_valid)
                    cnt_pb_compute++;
                $display("EV %s c=%0d PB_OUT prev_valid=%0b last=%0b",
                         test_name, cycle, dut.pb_m_prev_valid, dut.pb_m_last);
            end
            if (dut.x_conj_svalid && dut.x_conj_sready) cnt_x_in++;
            if (dut.y_conj_svalid && dut.y_conj_sready) cnt_y_in++;
            if (dut.x_conj_mvalid && dut.x_conj_mready) cnt_x_out++;
            if (dut.y_conj_mvalid && dut.y_conj_mready) cnt_y_out++;
            if (dut.pol_s_valid && dut.pol_s_ready)     cnt_pol_in++;

            if (dut.pol_m_valid && dut.cordic_s_ready) begin
                cnt_cordic_in++;
                $display("EV %s c=%0d CORDIC_IN last=%0b",
                         test_name, cycle, dut.pol_m_last);
            end
            if (dut.u_cordic_atan2_axis.core_valid)
                cnt_cordic_core_out++;
            if (dut.u_cordic_atan2_axis.fifo_push)
                cnt_cordic_fifo_push++;

            if (dut.cordic_m_valid && dut.cordic_m_ready) begin
                cnt_cordic_out++;
                $display("EV %s c=%0d CORDIC_OUT last=%0b phase=%0d",
                         test_name, cycle, dut.cordic_m_last,
                         $signed(dut.cordic_m_phase));
            end

            if (dut.u_phase_unwrap_axis.out_valid) begin
                cnt_unwrap_core_out++;
                if (dut.u_phase_unwrap_axis.out_last)
                    cnt_unwrap_core_last++;
                $display("EV %s c=%0d UNWRAP_CORE_OUT last=%0b data=%0d wrap_full=%0b wrap_ready=%0b",
                         test_name, cycle,
                         dut.u_phase_unwrap_axis.out_last,
                         $signed(dut.u_phase_unwrap_axis.phase_out),
                         dut.u_phase_unwrap_axis.valid_reg,
                         dut.unwrap_m_tready);
            end

            if (dut.unwrap_m_tvalid && dut.unwrap_m_tready) begin
                cnt_unwrap_out++;
                if (dut.unwrap_m_tlast)
                    cnt_unwrap_last++;
                $display("EV %s c=%0d UNWRAP_OUT last=%0b data=%0d",
                         test_name, cycle, dut.unwrap_m_tlast,
                         $signed(dut.unwrap_m_tdata));
            end

            if (m_axis_tvalid && m_axis_tready) begin
                cnt_top_out++;
                if (m_axis_tlast)
                    cnt_top_last++;
                $display("EV %s c=%0d TOP_OUT index=%0d last=%0b data=%0d",
                         test_name, cycle, cnt_top_out, m_axis_tlast,
                         $signed(m_axis_tdata));
            end

            if (dut.u_phase_unwrap_axis.out_valid ||
                dut.u_phase_unwrap_axis.valid_reg ||
                dut.unwrap_m_tvalid || m_axis_tvalid) begin
                #1;
                $display("ST %s c=%0d core_out=%0b core_data=%0d prev_raw=%0d unwrap_acc=%0d wrap_v=%0b wrap_data=%0d spatial_ready=%0b top_v=%0b top_r=%0b",
                         test_name, cycle,
                         dut.u_phase_unwrap_axis.out_valid,
                         $signed(dut.u_phase_unwrap_axis.phase_out),
                         $signed(dut.u_phase_unwrap_axis.u_phase_unwrap.prev_raw_phase),
                         $signed(dut.u_phase_unwrap_axis.u_phase_unwrap.unwrap_phase_reg),
                         dut.u_phase_unwrap_axis.valid_reg,
                         $signed(dut.u_phase_unwrap_axis.phase_reg),
                         dut.unwrap_m_tready,
                         m_axis_tvalid, m_axis_tready);
            end
        end
    end

    initial begin
        rst_n          = 1'b0;
        s_axis_tvalid  = 1'b0;
        s_axis_tdata   = '0;
        s_axis_tlast   = 1'b0;
        m_axis_tready  = 1'b0;
        test_name      = "INIT";
        clear_counters();

        // TEST2-shaped case: N=5, K=3, therefore exactly two top outputs.
        test_name = "NO_BACKPRESSURE";
        reset_dut();
        m_axis_tready = 1'b1;
        send_frame(0, 5); // history warm-up frame
        send_frame(1, 5); // five compute transactions
        repeat (80) @(posedge clk);
        #2;
        print_summary(5);

        if (cnt_pb_compute == 5 && cnt_unwrap_out == 5 &&
            cnt_top_out == 2 && cnt_top_last == 1)
            $display("RESULT NO_BACKPRESSURE PASS: 5 compute transactions -> 2 top transactions");
        else
            $display("RESULT NO_BACKPRESSURE FAIL: transaction count mismatch");

        // Backpressure case: keep ready low until the first spatial result has
        // filled its output register, hold it there, then release.  Eight bins
        // leave enough consecutive traffic to expose an unwrap in-flight loss.
        test_name = "BACKPRESSURE";
        m_axis_tready = 1'b0;
        reset_dut();

        fork
            begin : drive_backpressure_case
                send_frame(2, 8);
                send_frame(3, 8);
            end
            begin : release_backpressure
                wait (m_axis_tvalid === 1'b1);
                $display("CONTROL BACKPRESSURE c=%0d first top valid observed; hold six more clocks", cycle);
                repeat (6) @(posedge clk);
                @(negedge clk);
                m_axis_tready = 1'b1;
                $display("CONTROL BACKPRESSURE c=%0d ready released", cycle);
            end
        join

        repeat (120) @(posedge clk);
        #2;
        print_summary(8);

        if (cnt_unwrap_core_out != cnt_unwrap_out)
            $display("RESULT BACKPRESSURE PROVED_LOSS: unwrap core produced %0d, wrapper transferred %0d",
                     cnt_unwrap_core_out, cnt_unwrap_out);
        else
            $display("RESULT BACKPRESSURE NO_UNWRAP_LOSS");

        $finish;
    end

endmodule
