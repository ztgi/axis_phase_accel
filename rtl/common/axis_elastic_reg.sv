//实现一个 1-entry AXI-Stream elastic register（带 ready/valid/tlast）
module axis_elastic_reg #(
  parameter int DATA_W = 32
)(
  input  logic clk,
  input  logic rst_n,

  input  logic          s_valid,
  input  logic [DATA_W-1:0] s_data,
  input  logic        s_last,
  output logic        s_ready,

  output logic        m_valid,
  output logic [DATA_W-1:0] m_data,
  output logic        m_last,
  input  logic        m_ready
);

logic valid_reg;
logic [DATA_W-1:0] data_reg;
logic last_reg;

assign m_last = last_reg;
assign m_valid = valid_reg;
assign m_data = data_reg;
assign s_ready = m_ready||!valid_reg;


always_ff @( posedge clk or negedge rst_n ) begin 
  if(!rst_n) begin
    valid_reg <= 1'b0;
    data_reg  <= '0;
    last_reg  <= 1'b0;
  end else if (s_ready) begin
    valid_reg <= s_valid;
    if(s_valid) begin
      data_reg <= s_data;
      last_reg <= s_last;
    end
  end
end

endmodule