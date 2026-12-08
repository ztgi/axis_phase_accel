module prev_pulse_buffer#(
    parameter int DATA_W  = 32,
    parameter int DEPTH   = 8
)(
//输入
    input  logic               clk,
    input  logic               rst_n,
    input  logic               s_valid,
    input  logic               s_last,
    input  logic [DATA_W-1:0]  s_data,
    output  logic              s_ready,
    //输出
    output logic               m_valid,
    input  logic               m_ready,
    output logic [DATA_W-1:0]  m_previous_data,
    output logic [DATA_W-1:0]  m_current_data,
    output logic               m_last,
    output logic               m_prev_valid,
    output logic               prev_pluse_empty
);


localparam ADDR_W = (DEPTH<=1)?1:$clog2(DEPTH);


logic [DATA_W-1:0] bank_a [0:DEPTH-1];
logic [DATA_W-1:0] bank_b [0:DEPTH-1];
logic [ADDR_W-1:0] sample_index;
logic              bank_sel;
logic              history_valid;
logic              stage_ready;
logic              in_fire;


assign stage_ready = !m_valid||m_ready;
assign s_ready = stage_ready;
assign in_fire = s_valid&&s_ready;
assign prev_pluse_empty = !m_valid;

always_ff @(posedge clk or negedge rst_n) begin
   if(!rst_n) begin
       m_valid <= 1'b0;
   end else if(stage_ready) begin
       m_valid <= in_fire;
   end
end


always_ff @(posedge clk or negedge rst_n) begin
     if(!rst_n) begin
         history_valid <= 1'b0;
     end else if(in_fire&&s_last) begin
         history_valid <= 1'b1;
     end
end


always_ff @(posedge clk or negedge rst_n)  begin
      if(!rst_n) begin
           sample_index <= '0;
           bank_sel <= 1'b0;
      end else if (in_fire) begin
          if(s_last==1'b0) begin
              sample_index <= sample_index + 1'b1;
          end else         begin
              sample_index <= '0;
              bank_sel <= ~bank_sel;
          end
      end
end


always_ff @(posedge clk or negedge rst_n)  begin
     if(!rst_n) begin
         m_current_data <= '0;
         m_previous_data <= '0;
         m_last <= 1'b0;
         m_prev_valid <= 1'b0;
     end else if (in_fire) begin
         m_current_data <= s_data;
         m_last <= s_last;
         m_prev_valid <= history_valid;
         if(bank_sel==0)  begin
             bank_a[sample_index] <= s_data;
             m_previous_data <= bank_b[sample_index];
         end
         else if(bank_sel==1) begin
             bank_b[sample_index] <= s_data;
             m_previous_data <= bank_a[sample_index];
         end
     end
end
endmodule
