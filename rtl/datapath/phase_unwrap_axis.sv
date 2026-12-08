module phase_unwrap_axis #(

    parameter int   PHASE_W=16,
    parameter int   UNWRAP_W=32

)(

input  logic clk,
input  logic rst_n,


// AXIS input

input  logic                  s_axis_tvalid,
output logic                  s_axis_tready,

input  logic signed [PHASE_W-1:0]    s_axis_tdata,
input  logic                  s_axis_tlast,



// AXIS output

output logic                  m_axis_tvalid,
input  logic                  m_axis_tready,

output logic signed [UNWRAP_W-1:0]   m_axis_tdata,
output logic                  m_axis_tlast

);
localparam int CONST_W = PHASE_W + 2;

localparam logic signed [CONST_W-1:0] PI =
    (1 <<< (PHASE_W-1));

localparam logic signed [CONST_W-1:0] TWO_PI =
    (1 <<< PHASE_W);

logic signed [PHASE_W:0]       delta;
logic signed [CONST_W-1:0]     delta_ext;
logic signed [CONST_W-1:0]     delta_correct_ext;

logic signed [UNWRAP_W-1:0]    delta_unwrap_ext;
logic signed [UNWRAP_W-1:0]    unwrap_next;

logic signed [PHASE_W-1:0]     prev_raw_phase;
logic signed [UNWRAP_W-1:0]    unwrap_phase_reg;

logic                          need_init;

logic                          valid_reg;
logic                          last_reg;
logic signed [UNWRAP_W-1:0]    phase_reg;

assign m_axis_tvalid = valid_reg;
assign m_axis_tlast  = last_reg;
assign m_axis_tdata  = phase_reg;

assign s_axis_tready = !valid_reg||m_axis_tready;

assign delta =
    {s_axis_tdata[PHASE_W-1], s_axis_tdata}
  - {prev_raw_phase[PHASE_W-1], prev_raw_phase};


assign delta_ext =
    {{(CONST_W-(PHASE_W+1)){delta[PHASE_W]}},
      delta};
always_comb begin

    delta_correct_ext = delta_ext;

    if (delta_ext > PI)
        delta_correct_ext = delta_ext - TWO_PI;

    else if (delta_ext < -PI)
        delta_correct_ext = delta_ext + TWO_PI;


    delta_unwrap_ext =
        {{(UNWRAP_W-CONST_W){delta_correct_ext[CONST_W-1]}},
          delta_correct_ext};


    unwrap_next =
        unwrap_phase_reg + delta_unwrap_ext;
end

always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        prev_raw_phase  <= '0;
        unwrap_phase_reg <= '0;
        need_init       <= 1'b1;
        valid_reg       <= 1'b0;
        last_reg        <= 1'b0;
        phase_reg       <= 1'b0;
    end
    else if(s_axis_tready) begin
        valid_reg       <= s_axis_tvalid;
        if(s_axis_tvalid) begin
            last_reg        <= s_axis_tlast;
            prev_raw_phase  <= s_axis_tdata;
            need_init       <= s_axis_tlast;
            if(need_init) begin
                unwrap_phase_reg <=
                    {{(UNWRAP_W-PHASE_W){s_axis_tdata[PHASE_W-1]}},
                      s_axis_tdata};
                phase_reg <=
                    {{(UNWRAP_W-PHASE_W){s_axis_tdata[PHASE_W-1]}},
                      s_axis_tdata};
            end
            else begin
                unwrap_phase_reg    <= unwrap_next;
                phase_reg           <= unwrap_next;
            end
        end
    end
    end
endmodule