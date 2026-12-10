    `timescale 1ns/1ps

module tb_axis_phase_accel_top;

    //============================================================
    // Parameters
    //============================================================

    parameter int K = 2;

    localparam int RANGE_BINS = 16;
    localparam int FIFO_DEPTH = 8;
    localparam int LATENCY    = 16;
    localparam int CNT_W      = $clog2(FIFO_DEPTH + 1);

    localparam int PI_CODE     = (1 << 15);   // 32768
    localparam int TWO_PI_CODE = (1 << 16);   // 65536


    //============================================================
    // DUT signals
    //============================================================

    logic        clk;
    logic        rst_n;

    logic        s_axis_tvalid;
    logic        s_axis_tready;
    logic [63:0] s_axis_tdata;
    logic        s_axis_tlast;

    logic               m_axis_tvalid;
    logic               m_axis_tready;
    logic signed [32:0] m_axis_tdata;
    logic               m_axis_tlast;

    logic [CNT_W-1:0] dbg_reserved_count;
    logic [CNT_W-1:0] dbg_fifo_count;


    //============================================================
    // Reference model state
    //
    // 每次输入握手时 ref_update 推进一次，
    // 计算 conj → pol → cordic → unwrap → spatial diff，
    // 把期望的顶层输出 push 到 expected queue。
    //============================================================

    logic [63:0] prev_frame [0:RANGE_BINS-1];
    logic [63:0] curr_frame [0:RANGE_BINS-1];
    logic signed [31:0] unwrap_frame [0:RANGE_BINS-1];

    int           ref_frame;
    int           ref_bin;
    logic signed [31:0] ref_prev_raw;
    logic signed [31:0] ref_acc;

    int cordic_out_cnt;
    int unwrap_out_cnt;
    int stall_cycle_count;
    //============================================================
    // AXIS protocol checker state
    //============================================================

    logic         held         [0:6];
    logic [255:0] held_payload [0:6];


    //============================================================
    // Expected output queue & counters
    //============================================================

    logic signed [32:0] exp_data_q [$];
    logic               exp_last_q  [$];

    int error_count;
    int out_count;
    int out_last_count;


    //============================================================
    // DUT
    //============================================================

    axis_phase_datapath #(
        .RANGE_BINS (RANGE_BINS),
        .IQ_W       (16),
        .DATA_W     (64),
        .PHASE_W    (16),
        .UNWRAP_W   (32),
        .MAX_K      (K),
        .LATENCY    (LATENCY),
        .FIFO_DEPTH (FIFO_DEPTH),
        .CNT_W      (CNT_W)
    ) dut (
        .clk                (clk),
        .rst_n              (rst_n),
        .active_k           (8'(K)),
        .commit_pending     (1'b0),
        .pipeline_empty     (),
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


    //============================================================
    // Clock: 100 MHz
    //============================================================

    initial clk = 1'b0;
    always #5 clk = ~clk;


    //============================================================
    // CHECK task
    //============================================================

    task automatic check(
        input logic  condition,
        input string test_name
    );
    begin
        if (condition === 1'b1)
            $display("[%0t] PASSED: %s", $time, test_name);
        else begin
            $display("[%0t] FAILED: %s", $time, test_name);
            error_count++;
        end
    end
    endtask


    //============================================================
    // CORDIC oracle — 16-iteration fixed-point atan2
    //
    // 和 regression 里 reference_phase() 完全一致。
    //============================================================

    function automatic logic signed [15:0] reference_phase(
        input longint signed real_part,
        input longint signed imag_part
    );
        int angles[16] = '{
            8192, 4836, 2555, 1297,
             651,  326,  163,   81,
              41,   20,   10,    5,
               3,    1,    1,    0
        };
        longint signed x, y, old_x;
        logic signed [15:0] z;

        x = real_part * 65536;
        y = imag_part * 65536;
        z = 0;

        if (x < 0) begin x = -x; y = -y; z = -32768; end

        for (int i = 0; i < 16; i++) begin
            old_x = x;
            if (y > 0) begin
                x = x + (y >>> i);
                y = y - (old_x >>> i);
                z = z + angles[i];
            end else if (y < 0) begin
                x = x - (y >>> i);
                y = y + (old_x >>> i);
                z = z - angles[i];
            end
        end

        return z;
    endfunction


    //============================================================
    // Deterministic sample data — 和 regression sample() 一致
    //============================================================

    function automatic logic [63:0] sample(input int f, input int b);
        logic signed [15:0] xi, xq, yi, yq;
        real angle;

        angle = f * (2.7 + b * 0.83);
        xi = $rtoi((12000 - b * 71) * $cos(angle));
        xq = $rtoi((12000 - b * 71) * $sin(angle));
        yi = $rtoi((9000  + b * 53) * $cos(angle));
        yq = $rtoi((9000  + b * 53) * $sin(angle));

        return {yq, yi, xq, xi};
    endfunction


    //============================================================
    // AXIS Driver
    //
    // 在 negedge 驱动 valid/data/last，
    // 等到 posedge 握手完成后，下一半拍撤掉 valid。
    //============================================================

    task automatic send_axis(
        input logic [63:0]  data_i,
        input logic         last_i
    );
    begin
        @(negedge clk);
        s_axis_tvalid = 1'b1;
        s_axis_tdata  = data_i;
        s_axis_tlast  = last_i;

        while (1) begin
            @(posedge clk);
            if (s_axis_tvalid && s_axis_tready) break;
        end

        @(negedge clk);
        s_axis_tvalid = 1'b0;
        s_axis_tdata  = '0;
        s_axis_tlast  = 1'b0;
    end
    endtask


    //============================================================
    // send_frame: 驱动 n_bins 个采样，最后一个带 TLAST
    //============================================================

    task automatic send_frame(
        input int pattern_id,
        input int n_bins
    );
        for (int b = 0; b < n_bins; b++) begin
            @(negedge clk);

            s_axis_tvalid = 1'b1;
            s_axis_tdata  = sample(pattern_id, b);
            s_axis_tlast  = (b == n_bins - 1);

            while (1) begin
                @(posedge clk);
                if (s_axis_tvalid && s_axis_tready)
                    break;
            end
        end

        @(negedge clk);
        s_axis_tvalid = 1'b0;
        s_axis_tdata  = '0;
        s_axis_tlast  = 1'b0;
    endtask

    //============================================================
    // reset_dut
    //============================================================

    task automatic reset_dut;
    begin
        @(negedge clk);
        rst_n           = 1'b0;
        s_axis_tvalid   = 1'b0;
        s_axis_tdata    = '0;
        s_axis_tlast    = 1'b0;
        m_axis_tready   = 1'b1;
        
        repeat (5) @(posedge clk);

        @(negedge clk);
        rst_n = 1'b1;
    end
    endtask


    //============================================================
    // ref_update — 参考模型推进
    //
    // 每次输入握手时由 monitor 调用。
    // 计算整条链路: conj → pol → cordic → unwrap → spatial diff。
    // 期望的顶层输出 push 到 exp_data_q / exp_last_q。
    //============================================================

    task automatic ref_update(
        input logic [63:0] data,
        input logic        last
    );
        // 64-bit 中间变量，和 regression 一致，避免中间溢出
        longint signed a, b, p, q, yr, yi;
        // conj 结果 (33-bit)
        logic signed [32:0] xr, xi_c;
        // pol 结果 (34-bit)
        logic signed [33:0] pr, pi;
        // CORDIC 输出
        logic signed [15:0] phase;
        // unwrap delta
        logic signed [31:0] delta;
    begin
        curr_frame[ref_bin] = data;

        //------------------------------------------------------------
        // 仅在第二帧及以后（prev 有效）才做计算
        //------------------------------------------------------------
        if (ref_frame > 0) begin

            //--- conj_X = current_X * conj(prev_X) ---
            a = $signed(data[15:0]);
            b = $signed(data[31:16]);
            p = $signed(prev_frame[ref_bin][15:0]);
            q = $signed(prev_frame[ref_bin][31:16]);
            xr  = a * p + b * q;
            xi_c = b * p - a * q;

            //--- conj_Y = current_Y * conj(prev_Y) ---
            a = $signed(data[47:32]);
            b = $signed(data[63:48]);
            p = $signed(prev_frame[ref_bin][47:32]);
            q = $signed(prev_frame[ref_bin][63:48]);
            yr = a * p + b * q;
            yi = b * p - a * q;

            //--- pol = conj_X + conj_Y ---
            a = xr;  b = xi_c;
            pr = a + yr;
            pi = b + yi;

            //--- CORDIC ---
            phase = reference_phase(pr, pi);

            //--- Unwrap ---
            if (ref_bin == 0) begin
                ref_acc = phase;
            end else begin
                delta = phase - ref_prev_raw;
                if (delta >  PI_CODE) delta -= TWO_PI_CODE;
                if (delta < -PI_CODE) delta += TWO_PI_CODE;
                ref_acc += delta;
            end
            ref_prev_raw = phase;
            unwrap_frame[ref_bin] = ref_acc;

            //--- Spatial diff: 输出 = 当前 unwrapped - unwrapped[K bins 前] ---
            if (ref_bin >= K) begin
                exp_data_q.push_back(ref_acc - unwrap_frame[ref_bin - K]);
                exp_last_q.push_back(last);
            end
        end

        //------------------------------------------------------------
        // 帧边界处理
        //------------------------------------------------------------
        if (last) begin

            for (int j = 0; j < RANGE_BINS; j++)
                prev_frame[j] = curr_frame[j];  
            ref_frame++;
            ref_bin = 0;
        end else begin
            ref_bin++;
        end
    end
    endtask


    //============================================================
    // Monitor: input fire → ref_update; output fire → pop & compare
    //============================================================

    always @(posedge clk) begin
        if (!rst_n) begin
            cycle_count_reset();
            for(int i = 0 ; i<7 ;i++)   begin
                held         [i] = 0;
            end
        end else begin
            //--- INPUT MONITOR ---
            check_hold(0,dut.pb_m_valid,dut.pb_m_ready,{dut.pb_m_prev_valid, dut.pb_m_last, dut.pb_m_prev_data, dut.pb_m_data});
            check_hold(1,dut.x_conj_mvalid,dut.x_conj_mready,{dut.x_conj_mlast,dut.x_conj_real,dut.x_conj_imag});
            check_hold(2,dut.y_conj_mvalid,dut.y_conj_mready,{dut.y_conj_mlast,dut.y_conj_real,dut.y_conj_imag});
            check_hold(3,dut.pol_m_valid,dut.pol_m_ready,{dut.pol_m_last,dut.pol_m_real,dut.pol_m_imag});
            check_hold(4,dut.cordic_m_valid,dut.cordic_m_ready,{dut.cordic_m_last,dut.cordic_m_phase});
            check_hold(5,dut.unwrap_m_tvalid,dut.unwrap_m_tready,{dut.unwrap_m_tlast,dut.unwrap_m_tdata});
            check_hold(6,m_axis_tvalid,m_axis_tready,{m_axis_tlast,m_axis_tdata});
          
            check_fork_atomicity();
            check_join_atomicity();

            //--- QUEUE  MONITOR ---
            if (dut.cordic_m_valid && dut.cordic_m_ready)
                cordic_out_cnt++;

            if (dut.unwrap_m_tvalid && dut.unwrap_m_tready)
                unwrap_out_cnt++;
            //--- OUTPUT MONITOR ---
            if (m_axis_tvalid && m_axis_tready) begin
                if (exp_data_q.size() == 0) begin
                    $display("[%0t] FAILED: DUT produced unexpected output", $time);
                    error_count++;
                end else begin
                    logic signed [32:0] exp_data;
                    logic               exp_last;
                    exp_data = exp_data_q.pop_front();
                    exp_last = exp_last_q.pop_front();

                    if (m_axis_tdata !== exp_data) begin
                        $display("[%0t] FAILED DATA: DUT=%0d EXPECTED=%0d",
                                 $time, $signed(m_axis_tdata), $signed(exp_data));
                        error_count++;
                    end
                    if (m_axis_tlast !== exp_last) begin
                        $display("[%0t] FAILED LAST: DUT=%0b EXPECTED=%0b",
                                 $time, m_axis_tlast, exp_last);
                        error_count++;
                    end
                end
                out_count++;
                if (m_axis_tlast) out_last_count++;
            end  
            if (s_axis_tvalid && s_axis_tready)
                ref_update(s_axis_tdata, s_axis_tlast);
        end
    end

    task automatic cycle_count_reset;
    begin
        ref_frame     = 0;
        ref_bin       = 0;
        ref_prev_raw  = 0;
        ref_acc       = 0;
        cordic_out_cnt= 0;
        unwrap_out_cnt= 0;
        out_count     = 0;
        out_last_count = 0;

        for (int i = 0; i < RANGE_BINS; i++) begin
            prev_frame[i]    = 0;
            curr_frame[i]    = 0;
            unwrap_frame[i]  = 0;
        end

        exp_data_q.delete();
        exp_last_q.delete();
    end
    endtask
      
    task automatic check_hold(
    input int           id,
    input logic         v,
    input logic         r,
    input logic [255:0] payload
    );
    begin
        if (held[id]) begin
            if (v !== 1'b1 || payload !== held_payload[id]) begin
                $error("AXIS hold violation"); 
                error_count++;
            end
        end

        held[id] = v&&!r;

        if (held[id])
            held_payload[id] = payload;
    end
    endtask
    

    task automatic check_fork_atomicity;
        logic pb_fire;
        logic x_fire;
        logic y_fire;
        begin
            pb_fire = dut.pb_m_valid
                   && dut.pb_m_ready;

            x_fire  = dut.x_conj_svalid
                   && dut.x_conj_sready;

            y_fire  = dut.y_conj_svalid
                   && dut.y_conj_sready;

            if (dut.pb_m_prev_valid) begin
                if ((pb_fire !== x_fire) ||
                    (pb_fire !== y_fire)) begin

                    $error("FORK atomicity violation: pb=%0b x=%0b y=%0b",
                           pb_fire, x_fire, y_fire);
                    error_count++;
                end
            end
        end
    endtask

    task automatic check_join_atomicity;
        logic pol_in_fire;
        logic x_out_fire;
        logic y_out_fire;
    begin
        pol_in_fire = dut.pol_s_valid
                   && dut.pol_s_ready;
    
        x_out_fire = dut.x_conj_mvalid
                  && dut.x_conj_mready;
    
        y_out_fire = dut.y_conj_mvalid
                  && dut.y_conj_mready;
    
        if ((pol_in_fire !== x_out_fire) ||
            (pol_in_fire !== y_out_fire)) begin
            $error("JOIN atomicity violation: pol=%0b x=%0b y=%0b",
                   pol_in_fire, x_out_fire, y_out_fire);
            error_count++;
        end
    end
    endtask

    //============================================================
    // drain_and_check: 等管道排空后校验输出数量
    //============================================================

    task automatic drain_and_check(
        input int frames,
        input int n_bins
    );
        int expected_outputs;
        int expected_lasts;
        bit drained;
    begin
        m_axis_tready = 1;

        //--- 等待管道排空 ---
        drained = 0;
        for (int w = 0; w < 1600; w++) begin
            @(negedge clk);
            if (exp_data_q.size() == 0 &&
                !m_axis_tvalid &&
                dbg_reserved_count == 0) begin
                drained = 1;
                break;
            end
        end

        if (!drained) begin
            $display("[%0t] FAILED: drain timeout", $time);
            error_count++;
        end

        //--- 多等 64 拍，抓迟到/多余的输出 ---
        repeat (64) @(negedge clk);

        expected_outputs = (frames - 1) * ((n_bins > K) ? (n_bins - K) : 0);
        expected_lasts   = (n_bins > K) ? (frames - 1) : 0;

        check(out_count      == expected_outputs,
              $sformatf("output count: %0d (expected %0d)", out_count, expected_outputs));
        check(out_last_count == expected_lasts,
              $sformatf("last count: %0d (expected %0d)", out_last_count, expected_lasts));
        check(exp_data_q.size() == 0,
              "expected queue empty after drain");

        $display("[%0t] DRAIN OK: frames=%0d n_bins=%0d out=%0d last=%0d",
                 $time, frames, n_bins, out_count, out_last_count);
    end
    endtask


    //============================================================
    //
    //   MAIN TEST
    //
    //============================================================

    initial begin

        error_count = 0;
        s_axis_tvalid = 1'b0;
        s_axis_tdata  = '0;
        s_axis_tlast  = 1'b0;
        m_axis_tready = 1'b0;
        rst_n         = 1'b0;
        stall_cycle_count = 0;
        reset_dut();


        //========================================================
        // TEST 1: SMOKE
        //
        // 两帧相同数据 → 输出全 0，数量 = (frames-1)*(NBIN-K)
        //========================================================

        $display("\n========== TEST 1: SMOKE ==========\n");

        m_axis_tready = 1'b1;
        send_frame(0, K + 2);     // frame 0: 建立历史，无输出
        send_frame(0, K + 2);     // frame 1: 与 frame 0 相同 → 输出全 0
        drain_and_check(2, K + 2);


        //========================================================
        // TEST 2: STALL
        //
        // 先堵住输出端 60 拍，再释放，确认不丢数据
        //========================================================

        $display("\n========== TEST 2: STALL ==========\n");

        reset_dut();
        m_axis_tready = 1'b1;

        // 先正常发送第一帧，建立历史（backpressure 时上游会停顿，不堵不行）
        send_frame(0, K + 6);

        // 发第二帧，同时后台进程控制输出端：
        //   等 DUT 出现第一个有效输出后堵住 60 拍，再释放
        fork
            send_frame(1, K + 6);

            begin
                wait (m_axis_tvalid === 1'b1);

                @(negedge clk);
                m_axis_tready = 1'b0;

                repeat (60) @(negedge clk);

                m_axis_tready = 1'b1;
            end
        join

        drain_and_check(2, K + 6);
        $display("STALL COUNTS: cordic=%0d unwrap=%0d top=%0d",
         cordic_out_cnt, unwrap_out_cnt, out_count);

        //========================================================
        // TEST 3: Random STALL
        //
        // 先堵住输出端 60 拍，再释放，确认不丢数据
        //========================================================

        $display("\n========== TEST 3: Random STALL ==========\n");

        reset_dut();
        m_axis_tready = 1'b1;

        // 先正常发送第一帧，建立历史（backpressure 时上游会停顿，不堵不行）
        send_frame(0, K + 6);

        // 发第二帧，同时后台进程控制输出端：
        //   等 DUT 出现第一个有效输出后堵住 60 拍，再释放
        fork
            send_frame(1, K + 6);

            begin
                wait (m_axis_tvalid === 1'b1);

                repeat (100) begin
                    @(negedge clk);
                    m_axis_tready = $urandom_range(0, 1);
                    // 在这里每拍随机更新 ready
                end

                @(negedge clk);
                m_axis_tready = 1'b1;
            end
        join

        drain_and_check(2, K + 6);
        $display("STALL COUNTS: cordic=%0d unwrap=%0d top=%0d",
         cordic_out_cnt, unwrap_out_cnt, out_count);
        //========================================================
        // TEST 4: CONTINUOUS
        //
        // 6 帧连续不同数据，验证流水线持续工作
        //========================================================

        $display("\n========== TEST 4: CONTINUOUS ==========\n");

        reset_dut();
        m_axis_tready = 1'b1;

        for (int f = 0; f < 6; f++)
            send_frame(f, RANGE_BINS);

        drain_and_check(6, RANGE_BINS);


        //========================================================
        // TEST 5: RESET_PENDING
        //
        // 发送数据 → 管道有未完成事务 → 强制 reset → 重新发送
        // 验证 reset 后无残留脏数据，重新发送正确
        //========================================================

        $display("\n========== TEST 5: RESET_PENDING ==========\n");

        reset_dut();
        m_axis_tready = 1'b1;

        send_frame(0, K + 3);
        send_frame(1, K + 3);

        // 等输出端出现 valid（说明管道已经有未完成事务）
        wait (m_axis_tvalid === 1'b1);

        // 强制 reset，清空所有管道状态
        reset_dut();

        // 多等几拍确认没有残留输出
        repeat (64) @(negedge clk);
        check(m_axis_tvalid === 1'b0, "RESET: no stale output after reset");

        // 重新发送并验证
        m_axis_tready = 1'b1;
        send_frame(0, K + 2);
        send_frame(1, K + 2);
        drain_and_check(2, K + 2);


        //========================================================
        // SUMMARY
        //========================================================

        $display("\n====================================");
        if (error_count == 0)
            $display("       ALL TESTS PASSED");
        else
            $display("       TEST FAILED: %0d errors", error_count);
        $display("====================================\n");

        $finish;
    end


    //============================================================
    // Watchdog
    //============================================================

    initial begin
        #2000000;
        $display("[%0t] FAILED: global watchdog timeout", $time);
        $fatal(1, "driver or sink deadlocked");
    end

endmodule
