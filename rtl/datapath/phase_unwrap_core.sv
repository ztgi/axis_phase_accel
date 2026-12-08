module phase_unwrap_core #(
    parameter int PHASE_W  = 16,
    parameter int UNWRAP_W = 32
)(
    input  logic clk,
    input  logic rst_n,

    input  logic                  in_valid,
    input  logic signed [PHASE_W-1:0] phase_in,
    input  logic                  in_last,

    output logic                  out_valid,
    output logic signed [UNWRAP_W-1:0] phase_out,
    output logic                  out_last
);
localparam int CONST_W = PHASE_W +2;
localparam logic signed [CONST_W-1:0] PI = 
    (1<<<(PHASE_W-1));
localparam logic signed [CONST_W-1:0] TWO_PI = 
    (1<<<PHASE_W);

//改变量
logic signed [PHASE_W:0]    delta;
logic signed [CONST_W-1:0]  delta_ext;
logic signed [CONST_W-1:0]  delta_correct_ext;
//展开相位
logic signed [UNWRAP_W-1:0] delta_unwrap_ext;
logic signed [UNWRAP_W-1:0] unwrap_next;
//历史相位
logic signed [PHASE_W-1:0]  prev_raw_phase;
logic signed [UNWRAP_W-1:0] unwrap_phase_reg;
//是否需要初始化
logic                       need_init;

assign delta = {phase_in[PHASE_W-1],phase_in} - {prev_raw_phase[PHASE_W-1],prev_raw_phase};
assign delta_ext = {{(CONST_W-PHASE_W-1){delta[PHASE_W]}},delta};

always_comb begin 
    delta_correct_ext = delta_ext;
    if(delta>PI)
        delta_correct_ext = delta_ext - TWO_PI;
    else if(delta_ext<-PI)
        delta_correct_ext = delta_ext + TWO_PI;
    
    delta_unwrap_ext = {{(UNWRAP_W-CONST_W){delta_correct_ext[CONST_W-1]}},delta_correct_ext};

    unwrap_next = unwrap_phase_reg + delta_unwrap_ext;
end

always_ff @(posedge clk or negedge rst_n) begin 
    if(!rst_n)  begin
        prev_raw_phase  <= '0;
        unwrap_phase_reg<= '0;
        need_init       <= 1'b1;

        phase_out       <= '0;
        out_valid       <= 1'b0;
        out_last        <= 1'b0;
    end else begin
        //默认没有输出
        out_valid       <= 1'b0;
        out_last        <= 1'b0;
        if(in_valid)    begin
            //每个有效输入都保存为下一点的raw history
            prev_raw_phase <= phase_in;
            if(need_init)   begin
                //当前trace第一个点
                unwrap_phase_reg <= {{(UNWRAP_W-PHASE_W){phase_in[PHASE_W-1]}},phase_in};
                phase_out        <= {{(UNWRAP_W-PHASE_W){phase_in[PHASE_W-1]}},phase_in};
            end
            else    begin
                //普通点
                unwrap_phase_reg <= unwrap_next;
                phase_out        <= unwrap_next;
            end

            out_valid <= 1'b1;
            out_last  <= in_last;
            //当前点处理完后决定下一点是否需要初始化
            need_init <= in_last;
        end
    end
    
end
endmodule