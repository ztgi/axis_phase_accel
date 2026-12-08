`timescale 1ns/1ps

module tb_prev_pulse_buffer;

localparam int DATA_W = 8;
localparam int DEPTH  = 2;

logic                  clk;
logic                  rst_n;

logic                  s_valid;
logic                  s_last;
logic [DATA_W-1:0]     s_data;
logic                  s_ready;

logic                  m_valid;
logic                  m_ready;
logic [DATA_W-1:0]     m_previous_data;
logic [DATA_W-1:0]     m_current_data;
logic                  m_last;
logic                  m_prev_valid;

int error_count;


//============================================================
// DUT
//============================================================
prev_pulse_buffer #(
    .DATA_W (DATA_W),
    .DEPTH  (DEPTH)
) dut (
    .clk             (clk),
    .rst_n           (rst_n),

    .s_valid         (s_valid),
    .s_last          (s_last),
    .s_data          (s_data),
    .s_ready         (s_ready),

    .m_valid         (m_valid),
    .m_ready         (m_ready),
    .m_previous_data (m_previous_data),
    .m_current_data  (m_current_data),
    .m_last          (m_last),
    .m_prev_valid    (m_prev_valid)
);


//============================================================
// Clock: 100 MHz
//============================================================
initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
end


//============================================================
// 自动检查任务
//============================================================
task automatic check(
    input logic  condition,
    input string test_name
);
begin
    if (condition === 1'b1) begin
        $display("[%0t] PASS: %s", $time, test_name);
    end
    else begin
        $display("[%0t] FAIL: %s", $time, test_name);
        error_count++;
    end
end
endtask


//============================================================
// 发送一个 sample
//
// 核心：
// s_valid/data/last 必须一直保持，直到 s_ready=1，
// 然后在下一个 posedge 真正完成 in_fire。
//============================================================
task automatic send_sample(
    input logic [DATA_W-1:0] data,
    input logic              last
);
begin
    // 在下降沿改变输入，避免和 DUT 的 posedge 时序逻辑竞争
    @(negedge clk);

    s_valid = 1'b1;
    s_data  = data;
    s_last  = last;

    // 如果 DUT 正在反压，就一直保持输入
    while (s_ready !== 1'b1) begin
        @(negedge clk);
    end

    // 下一上升沿发生：
    // in_fire = s_valid && s_ready
    @(posedge clk);

    // 到下降沿再撤销输入
    @(negedge clk);

    s_valid = 1'b0;
    s_data  = '0;
    s_last  = 1'b0;
end
endtask


//============================================================
// Main Test
//============================================================
initial begin

    error_count = 0;

    rst_n   = 1'b0;
    s_valid = 1'b0;
    s_last  = 1'b0;
    s_data  = '0;
    m_ready = 1'b0;


    //========================================================
    // TEST 0: Reset
    //========================================================
    repeat (3) @(posedge clk);

    @(negedge clk);
    rst_n = 1'b1;

    @(posedge clk);
    #1;

    check(
        (m_valid === 1'b0) &&
        (s_ready === 1'b1),
        "Reset state"
    );


    //========================================================
    // TEST 1: 第一帧
    //
    // Frame A:
    // index 0 -> A0
    // index 1 -> A1(last)
    //
    // 第一帧不存在 previous frame
    // 所以 m_prev_valid 必须为0
    //========================================================
    m_ready = 1'b1;

    send_sample(8'hA0, 1'b0);

    check(
        (m_valid        === 1'b1) &&
        (m_current_data === 8'hA0) &&
        (m_prev_valid   === 1'b0) &&
        (m_last         === 1'b0),
        "Frame0 sample0: current=A0, prev invalid"
    );


    send_sample(8'hA1, 1'b1);

    check(
        (m_valid        === 1'b1) &&
        (m_current_data === 8'hA1) &&
        (m_prev_valid   === 1'b0) &&
        (m_last         === 1'b1),
        "Frame0 sample1: current=A1, prev invalid, last=1"
    );


    //========================================================
    // TEST 2: 第二帧第0个采样
    //
    // Frame B:
    // current = B0
    // previous = A0
    //========================================================
    send_sample(8'hB0, 1'b0);

    check(
        (m_valid         === 1'b1) &&
        (m_current_data  === 8'hB0) &&
        (m_previous_data === 8'hA0) &&
        (m_prev_valid    === 1'b1) &&
        (m_last          === 1'b0),
        "Frame1 sample0: B0 paired with A0"
    );


    //========================================================
    // 先让 B0/A0 被下游真正取走
    //========================================================
    @(posedge clk);
    #1;

    check(
        m_valid === 1'b0,
        "B0/A0 consumed"
    );


    //========================================================
    // TEST 3: 第二帧第1个采样 + 反压
    //
    // 先让输出槽为空，再令 m_ready=0。
    //
    // 即使 m_ready=0：
    // 因为当前 m_valid=0，stage_ready=1，
    // 所以 B1 仍然可以进入空的输出槽。
    //========================================================
    @(negedge clk);
    m_ready = 1'b0;

    send_sample(8'hB1, 1'b1);

    check(
        (m_valid         === 1'b1) &&
        (s_ready         === 1'b0) &&
        (m_current_data  === 8'hB1) &&
        (m_previous_data === 8'hA1) &&
        (m_prev_valid    === 1'b1) &&
        (m_last          === 1'b1),
        "Frame1 sample1: B1 paired with A1 and stalled"
    );


    //========================================================
    // TEST 4: 连续反压3拍，所有输出必须保持
    //========================================================
    repeat (3) begin
        @(posedge clk);
        #1;

        check(
            (m_valid         === 1'b1) &&
            (s_ready         === 1'b0) &&
            (m_current_data  === 8'hB1) &&
            (m_previous_data === 8'hA1) &&
            (m_prev_valid    === 1'b1) &&
            (m_last          === 1'b1),
            "Backpressure holds output stable"
        );
    end


    //========================================================
    // TEST 5: 解除反压
    //========================================================
    @(negedge clk);
    m_ready = 1'b1;

    @(posedge clk);
    #1;

    check(
        (m_valid === 1'b0) &&
        (s_ready === 1'b1),
        "Release backpressure and consume B1/A1"
    );


    //========================================================
    // Final Result
    //========================================================
    if (error_count == 0) begin
        $display("");
        $display("======================================");
        $display("       ALL TESTS PASSED");
        $display("======================================");
    end
    else begin
        $display("");
        $display("======================================");
        $display("       TEST FAILED: %0d errors", error_count);
        $display("======================================");
    end

    $finish;
end

endmodule