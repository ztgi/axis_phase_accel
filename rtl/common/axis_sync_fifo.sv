module axis_sync_fifo#(
  parameter int DATA_W = 32,
  parameter int DEPTH = 8
)(
  input logic clk,
  input logic rst_n,

  input logic s_last,
  input logic s_valid,
  output logic s_ready,
  input logic [DATA_W-1:0] s_data,
  
  output logic m_last,
  output logic m_valid,
  input logic m_ready,
  output logic [DATA_W-1:0] m_data
);

localparam int PTR_W = (DEPTH<=1)?1:$clog2(DEPTH);
localparam int COUNT_W = (DEPTH<=1)?1:$clog2(DEPTH+1);

logic [DATA_W:0] mem [0:DEPTH-1];
logic [COUNT_W-1:0] count;
logic [PTR_W-1:0] wr_ptr;
logic [PTR_W-1:0] rd_ptr;
logic empty;
logic full;
logic in_fire;
logic out_fire;
assign full = (count==DEPTH);
assign empty = (count==0);
assign m_valid = !empty;
assign s_ready = !full||out_fire;
assign in_fire = s_valid&&s_ready;
assign out_fire= m_valid&&m_ready;
assign {m_last,m_data} = mem[rd_ptr];
//写存储器和写指针更新
always_ff @(posedge clk or negedge rst_n ) begin
  if(!rst_n) begin
    wr_ptr <= '0;
  end else if(in_fire) begin
    mem[wr_ptr] <= {s_last,s_data};
    if(wr_ptr==DEPTH-1) begin
      wr_ptr <= '0;
    end else begin
      wr_ptr <= wr_ptr + 1'b1;
    end
  end
end

//读存储器和读指针更新
always_ff @(posedge clk or negedge rst_n ) begin
  if(!rst_n) begin
    rd_ptr <= '0;
  end else if(out_fire) begin
    if(rd_ptr==DEPTH-1) begin
      rd_ptr <= '0;
    end else begin
      rd_ptr <= rd_ptr + 1'b1;
    end
  end
end

//count更新逻辑
always_ff @( posedge clk or negedge rst_n ) begin
  if(!rst_n)
    count <= '0;
  else begin
    case({in_fire,out_fire})
      2'b10 : count <= count + 1'b1;
      2'b01 : count <= count - 1'b1;
      default : count <= count;
    endcase
  end
end
endmodule