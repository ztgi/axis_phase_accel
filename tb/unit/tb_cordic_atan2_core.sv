`timescale 1ns/1ps 
module tb_cordic_atan2_core(); 
parameter int IN_W = 34; 
parameter int PHASE_W = 16; 
parameter int LATENCY = 16; 

logic clk; 
logic rst_n; 
logic s_valid; 
logic signed [IN_W-1:0] s_real; 
logic signed [IN_W-1:0] s_imag; 
logic s_last; 

logic m_valid; 
logic signed [PHASE_W-1:0] m_phase; 
logic m_last; 
int error_count; 
int signed phase_error; 
cordic_atan2_core #( 
  .IN_W(IN_W), 
  .PHASE_W(PHASE_W), 
  .LATENCY(LATENCY) 
  ) dut (
  .clk (clk ), 
  .rst_n (rst_n ), 
  .s_valid (s_valid), 
  .s_real (s_real ), 
  .s_imag (s_imag ), 
  .s_last (s_last ), 
  .m_valid (m_valid), 
  .m_phase (m_phase), 
  .m_last (m_last ) 
); 

initial begin 
  clk = 1'b0; 
  forever #5 clk = ~clk; 
  end 
  
task automatic send_vector( 
  input logic signed [IN_W-1:0] data_real, 
  input logic signed [IN_W-1:0] data_imag, 
  input logic last 
); begin 
  @(negedge clk); 
  s_valid = 1'b1; 
  s_real = data_real; 
  s_imag = data_imag; 
  s_last = last; 
  @(posedge clk); 
  @(negedge clk); 
  s_valid = 1'b0; 
  s_real ='0; 
  s_imag = '0; 
  s_last = 1'b0; 
  end 
endtask //automatic 
task automatic check( 
  input logic condition, 
  input string test_name 
); begin 
  if(condition === 1'b1) begin 
    $display("[%0t] PASS: %s",$time,test_name); 
  end else begin 
    $display("[%0t] FAIL: %s",$time,test_name); 
    error_count++; 
    end 
end 
endtask //automatic 

task automatic check_phase_tol( 
  input int signed expected, 
  input int tol, 
  input string name, 
  input logic condition 
); begin
  phase_error = $signed(m_phase) - expected; 
  if (phase_error < 0) 
    phase_error = -phase_error; 
    $display( "[%0t] phase=%0d expected=%0d error=%0d tol=%0d", $time, $signed(m_phase), expected, phase_error, tol ); 
    check( (phase_error <= tol) && (condition === 1'b1), name ); 
  end 
endtask 

initial begin 
  error_count = 0; 
  rst_n = 1'b0; 
  s_valid = 1'b0; 
  s_last = 1'b0; 
  s_real = '0; 
  s_imag = '0; 
  //======================================================== 
  // TEST 0: Reset 
  //======================================================== 
  repeat (3) @(posedge clk); 
  @(negedge clk); 
  rst_n = 1'b1; 
  @(posedge clk); 
  #1; 
  check((m_phase=== '0) && 
        (m_last==='0) && 
        (m_valid==='0), 
        "Reset state" 
  ); 
  //======================================================== 
  // TEST 1: (real,imag)-->(1,0) 
  //======================================================== 
  send_vector(1,0,0); 
  wait(m_valid === 1'b1); 
  #1; 
  check((m_valid === 1'b1) && 
        (m_phase === $signed(PHASE_W'(0))) && 
        (m_last === 1'b0), 
        "Angle 0 deg: vector (1,0)" 
  ); 
  //======================================================== 
  // TEST 2: (real,imag) -> (1,1) -> +45 deg 
  //======================================================== 
  send_vector(1,1,0); 
  repeat(LATENCY-1) 
  @(posedge clk);
  @(negedge clk); 
  check((m_valid === 1'b1) && 
        (m_phase === $signed(PHASE_W'(8192))) && 
        (m_last === 1'b0), 
        "Angle +45 deg: vector (1,1)" 
); 
//======================================================== 
// TEST 3: (real,imag) -> (0,1) -> +90 deg 
//======================================================== 
  send_vector(0,1,0); 
  repeat(LATENCY-1)
   @(posedge clk); 
   @(negedge clk); 
   check( (m_valid === 1'b1) && 
          (m_phase === $signed(PHASE_W'(16384))) && 
          (m_last === 1'b0), 
          "Angle +90 deg: vector (0,1)" 
    ); 

//======================================================== 
// TEST 4: (real,imag) -> (1,-1) -> -45 deg 
//======================================================== 
  send_vector(1,-1,0); 
  repeat(LATENCY-1) @(posedge clk); 
  @(negedge clk); 
  check((m_valid === 1'b1) && 
        (m_phase === $signed(PHASE_W'(-8192))) && 
        (m_last === 1'b0), 
        "Angle -45 deg: vector (1,-1)" 
); 
//======================================================== 
// TEST 5: (real,imag) -> (0,-1) -> -90 deg 
//======================================================== 
  send_vector(0,-1,0); 
  repeat(LATENCY-1) @(posedge clk); 
  @(negedge clk); 
  check((m_valid === 1'b1) && 
        (m_phase === $signed(PHASE_W'(-16384))) && 
        (m_last === 1'b0), 
        "Angle -90 deg: vector (0,-1)" 
); 
//======================================================== 
// TEST 6: (real,imag) -> (-1,1) -> +135 deg 
//======================================================== 
  send_vector(-1,1,0); 
  repeat(LATENCY-1) @(posedge clk); 
  @(negedge clk); 
  check((m_valid === 1'b1) && 
        (m_phase === $signed(PHASE_W'(24576))) && 
        (m_last === 1'b0), 
        "Angle +135 deg: vector (-1,1)" 
  ); 
  
//======================================================== 
// TEST 7: (real,imag) -> (-1,0) -> -180 deg 
//======================================================== 
  send_vector(-1,0,0); 
  repeat(LATENCY-1) @(posedge clk); 
  @(negedge clk); 
  check((m_valid === 1'b1) && 
        (m_phase === $signed(PHASE_W'(-32768))) && 
        (m_last === 1'b0), 
        "Angle -180 deg: vector (-1,0)" 
  ); 
//======================================================== 
// TEST 8: (real,imag) -> (-1,-1) -> -135 deg 
//======================================================== 
  send_vector(-1,-1,0); 
  repeat(LATENCY-1) @(posedge clk); 
  @(negedge clk); 
  check((m_valid === 1'b1) && 
        (m_phase === $signed(PHASE_W'(-24576))) && 
        (m_last === 1'b0), 
        "Angle -135 deg: vector (-1,-1)" 
  ); 
  
//======================================================== 
// TEST 9: (real,imag) -> ( 1_000_000,577_350) -> +30 deg 
//======================================================== 
  send_vector(1_000_000,577_350,0); 
  repeat(LATENCY-1) @(posedge clk); 
  @(negedge clk); 
  check_phase_tol( 5461, 3, "Angle +30 deg: vector (1_000_000,577_350)", (m_valid === 1'b1) && (m_last === 1'b0) ); 

//======================================================== 
// TEST 10: (real,imag) -> (-1_000_000,577_350) -> +150 deg 
//======================================================== 
  send_vector(-1_000_000, 577_350, 0); 
  repeat(LATENCY-1) @(posedge clk); 
  @(negedge clk); 
  check_phase_tol( 27307, 3, "Angle +150 deg: vector (-1_000_000,577_350)", (m_valid === 1'b1) && (m_last === 1'b0) ); 

//======================================================== 
// TEST 11: (real,imag) -> (-1_000_000,-577_350) -> -150 deg 
//======================================================== 
  send_vector(-1_000_000,-577_350,0); 
  repeat(LATENCY-1) @(posedge clk); 
  @(negedge clk); 
  check_phase_tol( -27307, 3, "Angle +30 deg: vector (-1_000_000,-577_350)", (m_valid === 1'b1) && (m_last === 1'b0) ); 

//======================================================== 
// TEST 12: (real,imag) -> (1_000_000,-577_350) -> -30 deg 
//======================================================== 
  send_vector(1_000_000,-577_350,0); 
  repeat(LATENCY-1) 
  @(posedge clk); 
  @(negedge clk); 
  check_phase_tol( -5461, 3, "Angle -30 deg: vector (1_000_000,-577_350)", (m_valid === 1'b1) && (m_last === 1'b0) ); 

//========================================================
// TEST 13: Continuous input, verify II = 1
//========================================================

  // 第1拍：(1,0) -> 0°
  @(negedge clk);
  s_valid = 1'b1;
  s_real  = 1;
  s_imag  = 0;
  s_last  = 1'b0;

  // 第2拍：(1,1) -> +45°
  @(negedge clk);
  s_valid = 1'b1;
  s_real  = 1;
  s_imag  = 1;
  s_last  = 1'b0;

  // 第3拍：(1,-1) -> -45°
  @(negedge clk);
  s_valid = 1'b1;
  s_real  = 1;
  s_imag  = -1;
  s_last  = 1'b0;

  // 第4拍：(-1,1) -> +135°，同时作为最后一笔
  @(negedge clk);
  s_valid = 1'b1;
  s_real  = -1;
  s_imag  = 1;
  s_last  = 1'b1;

  // 停止发送
  @(negedge clk);
  s_valid = 1'b0;
  s_real  = '0;
  s_imag  = '0;
  s_last  = 1'b0;


  // 等待第一笔输出
  wait (m_valid === 1'b1);
  #1;

  check(
      (m_valid === 1'b1) &&
      (m_phase === $signed(PHASE_W'(0))) &&
      (m_last === 1'b0),
      "II=1 output 0: angle 0 deg"
  );


  // 下一拍必须立刻出现第二笔
  @(posedge clk);
  #1;

  check(
      (m_valid === 1'b1) &&
      (m_phase === $signed(PHASE_W'(8192))) &&
      (m_last === 1'b0),
      "II=1 output 1: angle +45 deg"
  );


  // 再下一拍第三笔
  @(posedge clk);
  #1;

  check(
      (m_valid === 1'b1) &&
      (m_phase === $signed(PHASE_W'(-8192))) &&
      (m_last === 1'b0),
      "II=1 output 2: angle -45 deg"
  );


  // 再下一拍第四笔
  @(posedge clk);
  #1;

  check(
      (m_valid === 1'b1) &&
      (m_phase === $signed(PHASE_W'(24576))) &&
      (m_last === 1'b1),
      "II=1 output 3: angle +135 deg"
  );

//======================================================== 
// TEST 14: Continuous input, verify II = 1 
//======================================================== 
  // 第1拍：(1,0) -> 0° 
  @(negedge clk); 
  s_valid = 1'b1; 
  s_real = 1; 
  s_imag = 0; 
  s_last = 1'b0; 
  
  // 第2拍：(1,1) -> +45° 
  @(negedge clk); 
  s_valid = 1'b1; 
  s_real = 1; 
  s_imag = 1; 
  s_last = 1'b0; 
  
  // 第3拍：(1,-1) -> -45°
  @(negedge clk); 
  s_valid = 1'b0; 
  s_real = '0; 
  s_imag = '0; 
  s_last = 1'b0; 
  // 第4拍：(-1,1) -> +135°，同时作为最后一笔 
  @(negedge clk); 
  s_valid = 1'b1; 
  s_real = -1; 
  s_imag = 1; 
  s_last = 1'b1; 
  // 停止发送 
  @(negedge clk); 
  s_valid = 1'b0; 
  s_real = '0; 
  s_imag = '0; 
  s_last = 1'b0; 
  // 等待第一笔输出 
  wait (m_valid === 1'b1); 
  #1; 
  check((m_valid === 1'b1) && 
        (m_phase === $signed(PHASE_W'(0))) && 
        (m_last === 1'b0), 
        "Output before bubble: angle 0 deg" 
  ); 
  // 下一拍必须立刻出现第二笔 
  @(posedge clk); 
  #1; 
  check((m_valid === 1'b1) && 
        (m_phase === $signed(PHASE_W'(8192))) && 
        (m_last === 1'b0), 
        "Output before bubble: angle +45 deg" 
  ); 
  
  // 再下一拍第三笔 
  @(posedge clk); 
  #1; 
  check((m_valid === 1'b0), 
        "Bubble propagated correctly" 
  ); 
  
  // 再下一拍第四笔 
  @(posedge clk); 
  #1; 
  check((m_valid === 1'b1) && 
        (m_phase === $signed(PHASE_W'(24576))) && 
        (m_last === 1'b1), 
        "Output after bubble: angle +135 deg" 
  );
  $finish; 
end 
endmodule