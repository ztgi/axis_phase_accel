`timescale 1ns/1ps

module tb_complex_conj_mult;

localparam int DATA_W = 16;

logic clk;
logic rst_n;

logic s_valid;
logic s_last;
logic signed [DATA_W-1:0] current_i;
logic signed [DATA_W-1:0] current_q;
logic signed [DATA_W-1:0] previous_i;
logic signed [DATA_W-1:0] previous_q;
logic s_ready;

logic m_ready;
logic m_last;
logic m_valid;
logic signed [2*DATA_W:0] m_real;
logic signed [2*DATA_W:0] m_imag;

int error_count;
complex_conj_mult#(
    .DATA_W(DATA_W)
) dut (
    .clk (clk),
    .rst_n (rst_n),
    .s_valid (s_valid),
    .s_last (s_last),
    .current_i (current_i),
    .current_q (current_q),
    .previous_i (previous_i),
    .previous_q (previous_q),
    .s_ready (s_ready),
    .m_ready (m_ready),
    .m_last (m_last),
    .m_valid (m_valid),
    .m_real (m_real),
    .m_imag (m_imag)
);

//============================================================
// Clock: 100 MHz
//============================================================
initial begin
  clk = 1'b0;
  forever #5 clk = ~clk;
end

task automatic check(
  input logic condition,
  input string test_name
);
begin
  if(condition === 1'b1) begin
    $display("[%0t] PASS: %s",$time,test_name);
  end
  else begin
    $display("[%0t] FAIL: %s",$time,test_name);
    error_count++;
  end
end
endtask

task automatic send_sample_pairs(
  input logic signed [DATA_W-1:0] current_data_i,
  input logic signed [DATA_W-1:0] current_data_q,
  input logic signed [DATA_W-1:0] previous_data_i,
  input logic signed [DATA_W-1:0] previous_data_q,
  input logic last
);
  begin
    @(negedge clk);
    s_valid = 1'b1;
    current_i = current_data_i;
    current_q = current_data_q;
    previous_i = previous_data_i;
    previous_q = previous_data_q;
    s_last =last;

    while(s_ready !== 1'b1) begin
        @(negedge clk);
    end

    @(posedge clk);
    @(negedge clk);

    s_valid = 1'b0;
    current_i = '0;
    current_q = '0;
    previous_i = '0;
    previous_q = '0;
    s_last = 1'b0;
  end
endtask //automatic

initial begin
  error_count = 0;
  
  rst_n   = 1'b0;
  s_valid = 1'b0;
  s_last  = 1'b0;
  current_i = '0;
  current_q = '0;
  previous_i = '0;
  previous_q = '0;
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
  // TEST 1: 全正数，验证基本共轭复乘
  // current  -> 3+j2
  // previous -> 4+j1
  //========================================================
  m_ready = 1'b1;
  send_sample_pairs(16'sd3,16'sd2,16'sd4,16'sd1,1'b0);
  check(
      (m_valid        === 1'b1) &&
      (m_real         === 33'sd14) &&
      (m_imag         === 33'sd5) &&
      (m_last         === 1'b0),
      "Positive conjugate multiply"
  ); 
  //========================================================
  // TEST 2: 含负数，重点验证signed和符号扩展
  // current  -> -3+j2
  // previous -> 4-j1
  //========================================================
  send_sample_pairs(-16'sd3,16'sd2,16'sd4,-16'sd1,1'b0);
  check(
      (m_valid        === 1'b1) &&
      (m_real         === -33'sd14) &&
      (m_imag         === 33'sd5) &&
      (m_last         === 1'b0),
      "Signed conjugate multiply"
  );     
  //========================================================
  // TEST 3: 反压测试,保持反压三个周期
  //========================================================
  m_ready = 1'b0;
  repeat (3) begin
    @(negedge clk);

    check(
        (m_valid === 1'b1) &&
        (m_real  === -33'sd14) &&
        (m_imag  ===  33'sd5) &&
        (m_last  === 1'b0) &&
        (s_ready === 1'b0),
        "Backpressure holds output"
    );
  end
  //========================================================
  // TEST 4: 解除反压，旧结果被消费
  //========================================================
  m_ready = 1'b1;
  @(posedge clk);
  #1;
  check(
    m_valid===1'b0,"Release backpressure and consume output"
  );

$finish;
end

endmodule