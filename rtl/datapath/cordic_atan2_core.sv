module cordic_atan2_core #(   
    parameter int IN_W = 34,   
    parameter int PHASE_W = 16,   
    parameter int LATENCY = 16 ) (   
    input   logic                       clk,   
    input   logic                       rst_n,   
    input   logic                       s_valid,   
    input   logic signed [IN_W-1:0]     s_real,   
    input   logic signed [IN_W-1:0]     s_imag,   
    input   logic                       s_last,   
    output  logic                       m_valid,   
    output  logic signed [PHASE_W-1:0]  m_phase,   
    output  logic                       m_last 
); 
localparam logic signed [PHASE_W-1:0] ANGLE_LUT [0:15] = '{   
    16'sd8192,  //i=0  atan(1)       = 45.000°     
    16'sd4836,  //i=1  atan(1/2)     = 26.565°       
    16'sd2555,  //i=2  atan(1/4)     = 14.036°       
    16'sd1297,  //i=3  atan(1/8)     = 7.125°       
    16'sd651,   //i=4  atan(1/16)    = 3.576°     
    16'sd326,   //i=5  atan(1/32)    = 1.790°     
    16'sd163,   //i=6  atan(1/64)    = 0.895°     
    16'sd81,    //i=7  atan(1/128)   = 0.448°     
    16'sd41,    //i=8  atan(1/256)   = 0.224°     
    16'sd20,    //i=9     
    16'sd10,    //i=10   
    16'sd5,     //i=11   
    16'sd3,     //i=12   
    16'sd1,     //i=13   
    16'sd1,     //i=14   
    16'sd0      //i=15 
}; 
localparam int FRAC_W  = 16;//增加低位精度;减少每一级 >>> i 带来的量化损失
localparam int GUARD_W = 2;//增加高位余量;防止取负和 CORDIC 约 1.6467 倍幅值增长造成溢出
localparam int XY_W    = IN_W + FRAC_W + GUARD_W;
localparam logic signed [PHASE_W-1:0] NEG_PI = 
    {1'b1,{(PHASE_W-1){1'b0}}};

logic [LATENCY:0] valid_pipe; 
logic [LATENCY:0] last_pipe; 
logic signed [XY_W-1:0]     x_pipe [0:LATENCY]; 
logic signed [XY_W-1:0]     y_pipe [0:LATENCY]; 
logic signed [PHASE_W-1:0]  z_pipe [0:LATENCY]; 
logic signed [XY_W-1:0]     s_real_ext;
logic signed [XY_W-1:0]     s_imag_ext;

assign s_real_ext = $signed({
    {GUARD_W{s_real[IN_W-1]}},
    s_real,
    {FRAC_W{1'b0}}
});

assign s_imag_ext = $signed({
    {GUARD_W{s_imag[IN_W-1]}},
    s_imag,
    {FRAC_W{1'b0}}
});
//============================================================
// Quadrant preprocessing for atan2
//
// When real < 0 (quadrant II or III), negate both x and y.
// This is equivalent to rotating the input vector by 180 deg,
// moving it into the right half-plane where the basic CORDIC
// vectoring iterations can converge.
//
// The initial phase accumulator is set to -pi. Since phase is
// represented modulo 2*pi in PHASE_W-bit signed format,
// -pi and +pi represent the same angular boundary.
//
// 四象限预处理：
// real >= 0：向量已经位于右半平面，直接进入 CORDIC，z 初值为 0。
// real <  0：将 real/imag 同时取反，相当于预旋转 180°，
//            把第二/第三象限映射到第四/第一象限，使其进入基础
//            CORDIC 约 ±99.88° 的收敛范围；z 初值置为 -π。
// 相位采用模 2π 的 signed 二进制编码，因此 -π 可同时承担 ±π 边界补偿。
//
//============================================================
assign x_pipe[0] =
    s_real_ext[XY_W-1] ? -s_real_ext : s_real_ext;

assign y_pipe[0] =
    s_real_ext[XY_W-1] ? -s_imag_ext : s_imag_ext;

assign z_pipe[0] =
    s_real_ext[XY_W-1] ? NEG_PI : '0;
assign valid_pipe[0]  = s_valid; 
assign last_pipe[0]   = s_last; 
assign m_phase        = z_pipe[LATENCY]; 
assign m_valid        = valid_pipe[LATENCY]; 
assign m_last         = last_pipe[LATENCY]; 
genvar i; 
generate for (i = 0;i<LATENCY;i=i+1) begin : diff_loop   
    always_ff @(posedge clk or negedge rst_n) begin     
        if(!rst_n) begin       
            x_pipe[i+1]     <= '0;       
            y_pipe[i+1]     <= '0;       
            z_pipe[i+1]     <= '0;       
            valid_pipe[i+1] <= '0;       
            last_pipe[i+1]  <= '0;     
        end else if(y_pipe[i]>0) begin       
            x_pipe[i+1]     <= x_pipe[i] + (y_pipe[i]>>>i);       
            y_pipe[i+1]     <= y_pipe[i] - (x_pipe[i]>>>i);       
            z_pipe[i+1]     <= z_pipe[i] + ANGLE_LUT[i];       
            valid_pipe[i+1] <= valid_pipe[i];       
            last_pipe[i+1]  <= last_pipe[i];     
        end else if(y_pipe[i]<0) begin       
            x_pipe[i+1] <= x_pipe[i] - (y_pipe[i]>>>i);       
            y_pipe[i+1] <= y_pipe[i] + (x_pipe[i]>>>i);       
            z_pipe[i+1] <= z_pipe[i] - ANGLE_LUT[i];       
            valid_pipe[i+1] <= valid_pipe[i];       
            last_pipe[i+1]  <= last_pipe[i];     
        end else if (y_pipe[i]==0) begin       
            x_pipe[i+1] <= x_pipe[i];       
            y_pipe[i+1] <= y_pipe[i];       
            z_pipe[i+1] <= z_pipe[i];       
            valid_pipe[i+1] <= valid_pipe[i];       
            last_pipe[i+1]  <= last_pipe[i];     
        end   
    end 
end 
endgenerate 
endmodule