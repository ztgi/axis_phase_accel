module polarization_combine #(
  parameter int IN_W = 33 
     ) (     
  input   logic                       clk,
  input   logic                       rst_n,
  input   logic                       s_valid,
  output  logic                       s_ready,
  input   logic signed [IN_W-1:0]     x_real,
  input   logic signed [IN_W-1:0]     x_imag,
  input   logic signed [IN_W-1:0]     y_real,
  input   logic signed [IN_W-1:0]     y_imag,
  input   logic                       s_last,
  output  logic                       m_valid,
  input   logic                       m_ready,
  output  logic signed [IN_W:0]       m_real,
  output  logic signed [IN_W:0]       m_imag,
  output  logic                       m_last 
);
localparam int OUT_W = IN_W+1; 

logic                       stage_ready;
logic                       in_fire;
logic signed   [OUT_W-1:0]  x_real_ext;
logic signed   [OUT_W-1:0]  x_imag_ext;
logic signed   [OUT_W-1:0]  y_real_ext;
logic signed   [OUT_W-1:0]  y_imag_ext;
logic signed   [OUT_W-1:0]  real_calc;
logic signed   [OUT_W-1:0]  imag_calc;

assign stage_ready = !m_valid||m_ready;
assign s_ready = stage_ready;
assign in_fire = s_valid&&s_ready;
assign x_real_ext = {x_real[IN_W-1],x_real};
assign x_imag_ext = {x_imag[IN_W-1],x_imag};
assign y_real_ext = {y_real[IN_W-1],y_real};
assign y_imag_ext = {y_imag[IN_W-1],y_imag};
assign real_calc = x_real_ext + y_real_ext;
assign imag_calc = x_imag_ext + y_imag_ext;
//m_valid 更新
always_ff @(posedge clk or negedge rst_n) begin     
  if(!rst_n)  begin         
    m_valid <= 1'b0;     
    end else if(stage_ready) begin         
      m_valid <= in_fire;     
      end 
  end 
always_ff @(posedge clk or negedge rst_n) begin     
  if(!rst_n) begin         
    m_real <= '0;         
    m_imag <= '0;         
    m_last <= 1'b0;     
    end else if (in_fire) begin         
      m_real <= real_calc;         
      m_imag <= imag_calc;         
      m_last <= s_last;     
      end 
  end     
endmodule