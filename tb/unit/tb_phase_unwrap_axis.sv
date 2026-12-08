`timescale 1ns/1ps

module tb_phase_unwrap_axis();

    parameter int PHASE_W  = 16;
    parameter int UNWRAP_W = 32;

    localparam int PI_CODE     = (1 << (PHASE_W-1));  // 32768
    localparam int TWO_PI_CODE = (1 << PHASE_W);      // 65536


    //============================================================
    // DUT signals
    //============================================================

    logic clk;
    logic rst_n;

    logic                              s_axis_tvalid;
    logic                              s_axis_tready;
    logic signed [PHASE_W-1:0]         s_axis_tdata;
    logic                              s_axis_tlast;

    logic                              m_axis_tvalid;
    logic                              m_axis_tready;
    logic signed [UNWRAP_W-1:0]        m_axis_tdata;
    logic                              m_axis_tlast;


    int error_count;


    //============================================================
    // Reference model state
    //============================================================

    int signed      ref_prev_raw;
    longint signed  ref_unwrap;
    logic           ref_need_init;


    //============================================================
    // Expected queue
    //
    // 每发生一次 in_fire：
    //     reference model 算出 expected
    //     push_back()
    //
    // 每发生一次 out_fire：
    //     pop_front()
    //     和 DUT 比较
    //============================================================

    logic signed [UNWRAP_W-1:0] exp_data_q[$];
    logic                        exp_last_q[$];
    longint unsigned             exp_cycle_q[$];

    longint unsigned cycle_count;

    logic signed [UNWRAP_W-1:0] expected_data;
    logic                        expected_last;
    longint unsigned             expected_in_cycle;


    //============================================================
    // DUT
    //============================================================

    phase_unwrap_axis #(
        .PHASE_W  (PHASE_W),
        .UNWRAP_W (UNWRAP_W)
    ) dut (
        .clk            (clk),
        .rst_n          (rst_n),

        .s_axis_tvalid  (s_axis_tvalid),
        .s_axis_tready  (s_axis_tready),
        .s_axis_tdata   (s_axis_tdata),
        .s_axis_tlast   (s_axis_tlast),

        .m_axis_tvalid  (m_axis_tvalid),
        .m_axis_tready  (m_axis_tready),
        .m_axis_tdata   (m_axis_tdata),
        .m_axis_tlast   (m_axis_tlast)
    );


    //============================================================
    // Clock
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

        if (condition === 1'b1) begin

            $display("[%0t] PASSED: %s",
                     $time, test_name);

        end
        else begin

            $display("[%0t] FAILED: %s",
                     $time, test_name);

            error_count++;

        end

    end
    endtask


    //============================================================
    // AXIS Driver
    //
    // 重点：
    //
    // 数据一旦摆上接口：
    //
    // valid = 1
    // data  = A
    //
    // 就一直保持，
    // 直到 valid && ready 真正握手。
    //============================================================

    task automatic send_axis(
        input logic signed [PHASE_W-1:0] data_i,
        input logic                       last_i
    );
    begin

        // 在 negedge 改 stimulus，
        // 保证下一个 posedge 前已经稳定
        @(negedge clk);

        s_axis_tvalid = 1'b1;
        s_axis_tdata  = data_i;
        s_axis_tlast  = last_i;


        // --------------------------------------------
        // 等待真正的 AXIS handshake
        // --------------------------------------------

        while (1) begin

            @(posedge clk);

            if (s_axis_tvalid && s_axis_tready) begin

                $display(
                    "[%0t] INPUT FIRE: data=%0d last=%0b",
                    $time,
                    $signed(s_axis_tdata),
                    s_axis_tlast
                );

                break;

            end

        end


        // 握手已经完成
        // 下一半拍再撤掉 valid
        @(negedge clk);

        s_axis_tvalid = 1'b0;
        s_axis_tdata  = '0;
        s_axis_tlast  = 1'b0;

    end
    endtask


    //============================================================
    // Reference model
    //
    // 注意：
    // 它本身没有 @(posedge clk)
    //
    // 因此它不负责“时序”。
    //
    // 谁调用它，谁决定它在哪个时刻更新。
    //
    // 我们只在 in_fire 时调用。
    //============================================================

    task automatic ref_update(
        input logic signed [PHASE_W-1:0] phase_i,
        input logic                       last_i
    );

        int signed     current_raw;
        int signed     delta;
        longint signed unwrap_next;

        logic signed [UNWRAP_W-1:0] expected;

    begin

        current_raw = $signed(phase_i);


        //========================================================
        // 第一采样点
        //========================================================

        if (ref_need_init) begin

            unwrap_next = current_raw;

        end


        //========================================================
        // 普通采样点
        //========================================================

        else begin

            delta = current_raw - ref_prev_raw;


            if (delta > PI_CODE)

                delta = delta - TWO_PI_CODE;


            else if (delta < -PI_CODE)

                delta = delta + TWO_PI_CODE;


            unwrap_next = ref_unwrap + delta;

        end


        //========================================================
        // 产生 golden result
        //========================================================

        expected = unwrap_next;


        // 放入 expected queue
        exp_data_q.push_back(expected);
        exp_last_q.push_back(last_i);

        // 顺便记录 input fire 是第几拍
        // 后面可以观察 latency
        exp_cycle_q.push_back(cycle_count);


        //========================================================
        // Reference state update
        //========================================================

        ref_prev_raw  = current_raw;
        ref_unwrap    = unwrap_next;

        // 当前 last 决定“下一点是否初始化”
        ref_need_init = last_i;


        $display(
            "[%0t] REF PUSH : expected=%0d last=%0b queue_size=%0d",
            $time,
            expected,
            last_i,
            exp_data_q.size()
        );

    end
    endtask


    //============================================================
    // Monitor + Scoreboard
    //
    // 这是整份 TB 最值得你看的部分
    //============================================================

    always @(posedge clk) begin

        if (!rst_n) begin

            cycle_count = 0;

            ref_prev_raw  = 0;
            ref_unwrap    = 0;
            ref_need_init = 1'b1;

            exp_data_q.delete();
            exp_last_q.delete();
            exp_cycle_q.delete();

        end

        else begin

            cycle_count = cycle_count + 1;


            //====================================================
            // INPUT MONITOR
            //
            // DUT 真正接收一笔输入
            // → reference model 同步推进一次
            //====================================================

            if (s_axis_tvalid && s_axis_tready) begin

                ref_update(
                    s_axis_tdata,
                    s_axis_tlast
                );

            end


            //====================================================
            // OUTPUT MONITOR
            //
            // 下游真正消费一笔输出
            // → 从 expected queue 取最早的答案
            //====================================================

            if (m_axis_tvalid && m_axis_tready) begin


                // DUT居然有输出，但参考队列为空
                if (exp_data_q.size() == 0) begin

                    $display(
                        "[%0t] FAILED: DUT produced unexpected output",
                        $time
                    );

                    error_count++;

                end

                else begin

                    expected_data =
                        exp_data_q.pop_front();

                    expected_last =
                        exp_last_q.pop_front();

                    expected_in_cycle =
                        exp_cycle_q.pop_front();


                    //================================================
                    // Compare data
                    //================================================

                    if (m_axis_tdata !== expected_data) begin

                        $display(
                            "[%0t] FAILED DATA: DUT=%0d EXPECTED=%0d",
                            $time,
                            $signed(m_axis_tdata),
                            $signed(expected_data)
                        );

                        error_count++;

                    end

                    else begin

                        $display(
                            "[%0t] PASSED DATA: %0d",
                            $time,
                            $signed(m_axis_tdata)
                        );

                    end


                    //================================================
                    // Compare last
                    //================================================

                    if (m_axis_tlast !== expected_last) begin

                        $display(
                            "[%0t] FAILED LAST: DUT=%0b EXPECTED=%0b",
                            $time,
                            m_axis_tlast,
                            expected_last
                        );

                        error_count++;

                    end


                    //================================================
                    // 显示这笔 transaction 经历了多少拍
                    //
                    // m_ready始终为1时，
                    // 你可以观察这里是不是 2
                    //
                    // 有 stall 时可能 > 2
                    //================================================

                    $display(
                        "[%0t] OUTPUT FIRE: latency=%0d cycles, queue_size=%0d",
                        $time,
                        cycle_count - expected_in_cycle,
                        exp_data_q.size()
                    );

                end

            end

        end

    end


    //============================================================
    // Main Test
    //============================================================

    initial begin

        error_count = 0;

        s_axis_tvalid = 1'b0;
        s_axis_tdata  = '0;
        s_axis_tlast  = 1'b0;

        m_axis_tready = 1'b0;

        rst_n = 1'b0;


        //========================================================
        // RESET
        //========================================================

        repeat (3)
            @(posedge clk);

        @(negedge clk);

        rst_n = 1'b1;


        //========================================================
        // TEST 1
        // Normal transfer
        //
        // downstream始终ready
        // 可以观察 latency
        //========================================================

        $display("\n========== TEST 1 : NORMAL ==========\n");

        m_axis_tready = 1'b1;


        send_axis(16'sd8192,   1'b0);   // +45 deg
        send_axis(16'sd16384,  1'b0);   // +90 deg
        send_axis(16'sd24576,  1'b0);   // +135 deg
        send_axis(-16'sd24576, 1'b1);   // -135 deg / last


        // 等待所有输出出来
        repeat (8)
            @(posedge clk);


        check(
            exp_data_q.size() == 0,
            "NORMAL: expected queue empty"
        );


        //========================================================
        // TEST 2
        // Output stall
        //
        // 先让 downstream 不接收
        //========================================================

        $display("\n========== TEST 2 : STALL ==========\n");


        @(negedge clk);

        m_axis_tready = 1'b0;


        // 上一帧已经last，因此8192是新帧第一点
        send_axis(16'sd8192, 1'b0);


        // 等待结果真正出现在 AXIS output
        wait (m_axis_tvalid === 1'b1);


        @(negedge clk);

        check(
            s_axis_tready === 1'b0,
            "STALL: input ready deasserted"
        );


        // 保存stall开始时的输出
        expected_data = m_axis_tdata;
        expected_last = m_axis_tlast;


        //========================================================
        // 连续堵3拍
        //========================================================

        repeat (3) begin

            @(posedge clk);

            #1;

            check(
                m_axis_tvalid === 1'b1,
                "STALL: m_valid holds"
            );

            check(
                m_axis_tdata === expected_data,
                "STALL: m_data holds"
            );

            check(
                m_axis_tlast === expected_last,
                "STALL: m_last holds"
            );

        end


        //========================================================
        // 恢复ready
        //========================================================

        @(negedge clk);

        m_axis_tready = 1'b1;


        repeat (3)
            @(posedge clk);


        check(
            exp_data_q.size() == 0,
            "STALL RECOVERY: queue empty"
        );


        //========================================================
        // END
        //========================================================

        $display("\n====================================");

        if (error_count == 0)

            $display("ALL TESTS PASSED");

        else

            $display(
                "TEST FAILED: error_count = %0d",
                error_count
            );

        $display("====================================\n");


        $finish;

    end


endmodule