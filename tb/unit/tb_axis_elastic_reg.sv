`timescale 1ns/1ps

module tb_axis_elastic_reg;

    localparam int DATA_W = 32;

    // Testbench驱动DUT的输入
    logic              clk;
    logic              rst_n;

    logic              s_valid;
    logic [DATA_W-1:0] s_data;
    logic              s_last;
    logic              m_ready;

    // DUT返回给Testbench的输出
    logic              s_ready;
    logic              m_valid;
    logic [DATA_W-1:0] m_data;
    logic              m_last;

    // 实例化被测模块
    axis_elastic_reg #(
        .DATA_W(DATA_W)
    ) dut (
        .clk     (clk),
        .rst_n   (rst_n),

        .s_valid (s_valid),
        .s_data  (s_data),
        .s_last  (s_last),
        .s_ready (s_ready),

        .m_valid (m_valid),
        .m_data  (m_data),
        .m_last  (m_last),
        .m_ready (m_ready)
    );

    // 产生时钟：周期10ns，即100MHz
    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    // 产生复位，暂时还没有正式测试激励
    initial begin
        rst_n   = 1'b0;
        s_valid = 1'b0;
        s_data  = '0;
        s_last  = 1'b0;
        m_ready = 1'b0;

        // 保持复位几个时钟周期
      repeat (3) @(posedge clk);
      @(negedge clk);
      rst_n = 1'b1;

      // 等待组合信号和寄存器状态稳定
      @(negedge clk);

      // 测试1：复位状态
      if ((m_valid !== 1'b0) || (s_ready !== 1'b1)) begin
          $error("Reset check failed: m_valid=%b, s_ready=%b",
                m_valid, s_ready);
      end else begin
          $display("PASS: reset state");
      end

      // 测试2：下游阻塞时输入一笔A
      // 在下降沿设置输入，保证下一个上升沿前已经稳定
      s_valid = 1'b1;
      s_data  = 32'h0000_00A5;
      s_last  = 1'b0;
      m_ready = 1'b0;

      // 下一个上升沿发生输入握手，数据进入寄存器
      @(posedge clk);

      // 上升沿之后输入撤销
      @(negedge clk);
      s_valid = 1'b0;
      s_data  = '0;
      s_last  = 1'b0;

      // 此时A应该已经保存在输出寄存器中
      if ((m_valid !== 1'b1)              ||
          (m_data  !== 32'h0000_00A5)     ||
          (m_last  !== 1'b0)) begin

          $error("Store check failed: valid=%b data=%h last=%b",
                m_valid, m_data, m_last);
      end else begin
          $display("PASS: A stored while downstream stalled");
      end
      //m_ready持续为零三拍，检查m_valid、m_data、m_last三拍内不变
    // m_ready持续为0三拍，逐拍检查输出保持不变
      m_ready = 1'b0;

      repeat (3) begin
      @(negedge clk);

      if ((m_valid !== 1'b1)          ||
          (m_data  !== 32'h0000_00A5) ||
          (m_last  !== 1'b0)          ||
          (s_ready !== 1'b0)) begin

          $error("Stall check failed: valid=%b data=%h last=%b s_ready=%b",
                m_valid, m_data, m_last, s_ready);
      end else begin
          $display("PASS: stalled data stable at time %0t", $time);
      end
      end

      // 在下降沿提供B，保证下一个上升沿前输入稳定
      @(negedge clk);

      m_ready = 1'b1;
      s_valid = 1'b1;
      s_data  = 32'h0000_00B5;
      s_last  = 1'b1;

      // 此时尚未经过上升沿，输出仍应是旧数据A
      #1;

      if ((m_valid !== 1'b1)          ||
          (m_data  !== 32'h0000_00A5) ||
          (m_last  !== 1'b0)          ||
          (s_ready !== 1'b1)) begin

          $error("Before replace failed: valid=%b data=%h last=%b ready=%b",
                m_valid, m_data, m_last, s_ready);
      end else begin
          $display("PASS: A is output while B waits, time=%0t", $time);
      end

      // 中间经过一个上升沿：A被输出，B写入寄存器
      @(negedge clk);

      // 现在输出寄存器中应该保存B
      if ((m_valid !== 1'b1)          ||
          (m_data  !== 32'h0000_00B5) ||
          (m_last  !== 1'b1)) begin

          $error("After replace failed: valid=%b data=%h last=%b",
                m_valid, m_data, m_last);
      end else begin
          $display("PASS: B replaced A, time=%0t", $time);
      end

      // 避免B在下一个上升沿被重复输入
      s_valid = 1'b0;
      s_data  = '0;
      s_last  = 1'b0;

      @(negedge clk);
      s_valid = 1'b0;
      m_ready = 1'b1;

      @(posedge clk);
      @(negedge clk);

      if (m_valid !== 1'b0) begin
          $error("Buffer should be empty before throughput test");
      end
      // 下游始终准备接收
      m_ready = 1'b1;

      // ---------- 输入 C ----------
      @(negedge clk);
      s_valid = 1'b1;
      s_data  = 32'h0000_00C5;
      s_last  = 1'b0;

      @(posedge clk);
      @(negedge clk);

      // 此时检查输出C
      if ((m_valid !== 1'b1) ||
          (m_data  !== 32'h0000_00C5) ||
          (m_last  !== 1'b0)) begin
          $error("C check failed: valid=%b data=%h last=%b",
                m_valid, m_data, m_last);
      end

      // ---------- 同拍准备 D ----------
      s_valid = 1'b1;
      s_data  = 32'h0000_00D5;
      s_last  = 1'b0;

      @(posedge clk);
      @(negedge clk);

      // 此时C已经被接收，输出应变成D
      if ((m_valid !== 1'b1) ||
          (m_data  !== 32'h0000_00D5) ||
          (m_last  !== 1'b0)) begin
          $error("D check failed: valid=%b data=%h last=%b",
                m_valid, m_data, m_last);
      end

      // ---------- 同拍准备 E ----------
      s_valid = 1'b1;
      s_data  = 32'h0000_00E5;
      s_last  = 1'b1;

      @(posedge clk);
      @(negedge clk);

      // 此时D已经被接收，输出应变成E
      if ((m_valid !== 1'b1) ||
          (m_data  !== 32'h0000_00E5) ||
          (m_last  !== 1'b1)) begin
          $error("E check failed: valid=%b data=%h last=%b",
                m_valid, m_data, m_last);
      end

      // 不再提供新数据
      s_valid = 1'b0;
      s_data  = '0;
      s_last  = 1'b0;

      @(posedge clk);
      @(negedge clk);

      // E被接收后，缓冲器应为空
      if ((m_valid !== 1'b0) ||
          (s_ready !== 1'b1)) begin
          $error("Drain after E failed: m_valid=%b s_ready=%b",
                m_valid, s_ready);
      end else begin
          $display("PASS: continuous C/D/E throughput test, time=%0t",
                  $time);
      end
      // 暂时结束
      repeat (2) @(posedge clk);
      $finish;
      end

endmodule

