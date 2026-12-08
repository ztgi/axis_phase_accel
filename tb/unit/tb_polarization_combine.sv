`timescale 1ns/1ps
module tb_polarization_combine();

localparam int IN_W = 4;

logic clk;
logic rst_n;
logic s_valid;
logic signed [IN_W-1:0] x_real;
logic signed [IN_W-1:0] x_imag;
logic signed [IN_W-1:0] y_real;
logic signed [IN_W-1:0] y_imag;
logic s_ready;
logic s_last;

logic m_valid;
logic m_ready;
logic m_last;
logic signed [IN_W:0] m_real;
logic signed [IN_W:0] m_imag;
int error_count;
polarization_combine #(
  .IN_W(IN_W)
) dut (
  .clk (clk ),
  .rst_n (rst_n ),
  .s_valid (s_valid ),
  .s_ready (s_ready ),
  .x_real (x_real ),
  .x_imag (x_imag ),
  .y_real (y_real ),
  .y_imag (y_imag ),
  .s_last (s_last ),
  .m_valid (m_valid ),
  .m_ready (m_ready ),
  .m_real (m_real ),
  .m_imag (m_imag ),
  .m_last (m_last )
);

initial begin
  clk = 1'b0;
  forever #5 clk = ~clk;
end

task automatic check(
  input logic condition,
  input string test_name
);
begin
  if(condition===1'b1) begin
    $display("[%0t] PASS: %s",$time,test_name);
  end
  else begin
    $display("[%0t] FAIL: %s",$time,test_name);
    error_count++;
  end
end
endtask //automatic

task automatic send_sample_pair(
  input logic signed [IN_W-1:0] x_real_data,
  input logic signed [IN_W-1:0] x_imag_data,
  input logic signed [IN_W-1:0] y_real_data,
  input logic signed [IN_W-1:0] y_imag_data,
  input logic last
);
begin
  @(negedge clk);
  s_valid = 1'b1;
  x_real = x_real_data;
  x_imag = x_imag_data;
  y_real = y_real_data;
  y_imag = y_imag_data;
  s_last = last;
  while(s_ready !== 1'b1) begin
    @(negedge clk);
  end

  @(posedge clk);
  @(negedge clk);
  s_valid = 1'b0;
  x_real = '0;
  x_imag = '0;
  y_real = '0;
  y_imag = '0;
  s_last = 1'b0;


end
endtask //automatic
initial begin
error_count = 0;

rst_n = 1'b0;
s_valid = 1'b0;
s_last = 1'b0;
x_real = '0;
x_imag = '0;
y_real = '0;
y_imag = '0;
m_ready = 1'b0;

//========================================================
// TEST 0: Reset 
//======================================================== 
repeat (3) @(posedge clk); 

@(negedge clk); 
rst_n = 1'b1; 
@(posedge clk); 
#1; 
check((m_valid === 1'b0) && 
      (s_ready === 1'b1), 
      "Reset state" 
); 

m_ready = 1'b1; 
//======================================================== 
// TEST 1: Basic signed polarization combine 
//======================================================== 
send_sample_pair(4'sd4,-4'sd3,-4'sd4,4'sd7,1'b0); 
check((m_valid===1'b1)&& 
      (m_real===5'sd0)&& 
      (m_imag===5'sd4)&& 
      (m_last===1'b0), 
      "Basic signed polarization combine" 
); 
//======================================================== 
// TEST 2: Posetive polarization combine 
//======================================================== 
send_sample_pair(4'sd7,4'sd7,4'sd7,4'sd7,1'b0); 
check((m_valid===1'b1)&& 
      (m_real===5'sd14)&& 
      (m_imag===5'sd14)&& 
      (m_last===1'b0), 
      "Posetive polarization combine" 
); 
//======================================================== 
// TEST 3:Nagetive polarization combine 
//======================================================== 
send_sample_pair(-4'sd8,-4'sd8,-4'sd8,-4'sd8,1'b0); 
check((m_valid===1'b1)&& 
      (m_real===-5'sd16)&& 
      (m_imag===-5'sd16)&& 
      (m_last===1'b0), 
      "Nagetive polarization combine" 
); 

//======================================================== 
// TEST 4: Backpressure holds output 
//======================================================== 
m_ready = 1'b0; 
repeat (3) begin 
  @(negedge clk); 
  check((m_valid===1'b1)&& 
        (m_real===-5'sd16)&& 
        (m_imag===-5'sd16)&& 
        (m_last===1'b0)&& 
        (s_ready===1'b0), 
        "Backpressure holds output" 
); 
end 
//======================================================== 
// TEST 5: Release backpressure and consume output 
//======================================================== 
m_ready = 1'b1; 
@(posedge clk); 
#1; 
check(m_valid === 1'b0, 
      "Release backpressure and consume output" 
); 

$finish;


end
endmodule