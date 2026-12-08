module complex_conj_mult#(
    parameter int DATA_W = 16
)(
  //输入
  input logic clk,
  input logic rst_n,
  input logic s_valid,
  output logic s_ready,
  input logic signed [DATA_W-1:0] current_i,
  input logic signed [DATA_W-1:0] current_q,
  input logic signed [DATA_W-1:0] previous_i,
  input logic signed [DATA_W-1:0] previous_q,
  input logic s_last,

  //输出
  output logic m_valid,
  input logic m_ready,
  output logic signed [2*DATA_W:0] m_real,
  output logic signed [2*DATA_W:0] m_imag,
  output logic m_last
);
localparam int PROD_W = 2 * DATA_W;
localparam int OUT_W  = PROD_W + 1;

logic signed [PROD_W-1:0] prod_ac;
logic signed [PROD_W-1:0] prod_bd;
logic signed [PROD_W-1:0] prod_bc;
logic signed [PROD_W-1:0] prod_ad;
logic signed [OUT_W-1:0] prod_ac_ext;
logic signed [OUT_W-1:0] prod_bd_ext;
logic signed [OUT_W-1:0] prod_bc_ext;
logic signed [OUT_W-1:0] prod_ad_ext;
logic signed [OUT_W-1:0] real_calc;
logic signed [OUT_W-1:0] imag_calc;

assign prod_ac = current_i*previous_i;
assign prod_bd = current_q*previous_q;
assign prod_bc = current_q*previous_i;
assign prod_ad = current_i*previous_q;
//有符号数扩展：32 bit signed正数最高位是 0，前面补 0；负数最高位是 1，前面补 1
// ↓
// 33 bit signed
// ↓
// 再做加减
assign prod_ac_ext = {prod_ac[PROD_W-1],prod_ac};
assign prod_bd_ext = {prod_bd[PROD_W-1],prod_bd};
assign prod_bc_ext = {prod_bc[PROD_W-1],prod_bc};
assign prod_ad_ext = {prod_ad[PROD_W-1],prod_ad};
assign real_calc = prod_ac_ext+prod_bd_ext;
assign imag_calc = prod_bc_ext-prod_ad_ext;

assign stage_ready = !m_valid||m_ready;
assign s_ready = stage_ready;
assign in_fire = s_ready&&s_valid;

always_ff @(posedge clk or negedge rst_n) begin
if(!rst_n) begin
  m_valid <= 1'b0;
end else if(stage_ready) begin
  m_valid <= in_fire;
end
end

always_ff @(posedge clk or negedge rst_n) begin
if (!rst_n) begin
  m_real <= '0;
  m_imag <= '0;
  m_last <= 1'b0;
end
else if (in_fire) begin
  m_real <= real_calc;
  m_imag <= imag_calc;
  m_last <= s_last;
end
end
endmodule