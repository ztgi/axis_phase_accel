module axis_phase_datapath #(
parameter int RANGE_BINS    = 1024  ,   //上一脉冲缓存深度
parameter int IQ_W          = 16    ,   //IQ位宽
parameter int LATENCY       = 16    ,   //延迟级数
parameter int PHASE_W       = 16    ,   //CORDIC输出相位
parameter int FIFO_DEPTH    = 32    ,   //FIFO深度
parameter int CNT_W         = 6     ,   //缓冲计数
parameter int UNWRAP_W      = 32    ,   //解缠相位
parameter int unsigned MAX_K = 8    ,   //空间差分间隔上限
parameter int DATA_W        = 64
) (
input   logic                       clk             ,
input   logic                       rst_n           ,
//AXIS INPUT
input   logic                       s_axis_tvalid   ,
output  logic                       s_axis_tready   ,

input   logic [DATA_W-1:0]          s_axis_tdata    ,
input   logic                       s_axis_tlast    ,

//AXIS OUTPUT           
output  logic                       m_axis_tvalid   ,
input   logic                       m_axis_tready   ,
output  logic signed [UNWRAP_W:0]   m_axis_tdata    ,
output  logic                       m_axis_tlast    ,

//Debug
output  logic        [CNT_W-1:0]    dbg_reserved_count,                  
output  logic        [CNT_W-1:0]    dbg_fifo_count,

//配置
input   logic                       commit_pending,
output  logic                       pipeline_empty,
input   logic        [7:0]          active_k
);


//硬件里的“丢弃”通常不是擦除 bit，而是“不再给这些 bit 有效身份”。
// 每个 range_bin：

// {X_I, X_Q, Y_I, Y_Q}  共64 bit
//           │
//           ▼
// 共享双Bank历史缓存
//           │
//           ├── current X/Y
//           └── previous X/Y
//                 │
//         ┌───────┴───────┐
//         ▼               ▼
//      conj_X           conj_Y
//         │               │
//         └───────┬───────┘
//                 ▼
//       polarization_combine
//                 ▼
//              CORDIC
//                 ▼
//              unwrap
//                 ▼
//           spatial_diff

//prev_pluse_buffer模块
logic                       pb_m_valid;
logic                       pb_m_prev_valid;
logic   [DATA_W-1:0]        pb_m_data;
logic   [DATA_W-1:0]        pb_m_prev_data;
logic                       pb_s_ready;
logic                       pb_s_valid;
logic                       pb_m_last;
logic                       pb_m_ready;
logic                       prev_pluse_empty;
//complex_conj_mult模块x
logic                       x_conj_svalid;
logic   signed  [IQ_W-1:0]  cur_x_i;
logic   signed  [IQ_W-1:0]  cur_x_q;
logic   signed  [IQ_W-1:0]  prev_x_i;
logic   signed  [IQ_W-1:0]  prev_x_q;
logic                       x_conj_slast;
logic                       x_conj_sready;
logic                       x_conj_mready;
logic                       x_conj_mlast;
logic                       x_conj_mvalid;
logic   signed  [2*IQ_W:0]  x_conj_real;
logic   signed  [2*IQ_W:0]  x_conj_imag;
//complex_conj_mult模块y
logic                       y_conj_svalid;
logic   signed  [IQ_W-1:0]  cur_y_i;
logic   signed  [IQ_W-1:0]  cur_y_q;
logic   signed  [IQ_W-1:0]  prev_y_i;
logic   signed  [IQ_W-1:0]  prev_y_q;
logic                       y_conj_slast;
logic                       y_conj_sready;
logic                       y_conj_mready;
logic                       y_conj_mlast;
logic                       y_conj_mvalid;
logic   signed  [2*IQ_W:0]  y_conj_real;
logic   signed  [2*IQ_W:0]  y_conj_imag;

//ploarization_combine 模块
logic                       pol_s_valid;
logic                       pol_s_ready;
logic                       pol_s_last;
logic                       pol_m_valid;
logic                       pol_m_ready;
logic   signed [2*IQ_W+1:0] pol_m_real;
logic   signed [2*IQ_W+1:0] pol_m_imag;
logic                       pol_m_last;

//cordic 模块
logic                       cordic_s_ready;
logic                       cordic_m_valid;
logic                       cordic_m_ready;
logic  signed [PHASE_W-1:0] cordic_m_phase;
logic                       cordic_m_last;
//unwrap 模块
logic                       unwrap_s_ready;
logic                       unwrap_m_tvalid;
logic                       unwrap_m_tready;
logic signed [UNWRAP_W-1:0] unwrap_m_tdata;
logic                       unwrap_m_tlast;

//管理帧状态
logic frame_active;
logic input_allowed;
logic spatial_empty;
logic conj_pair_empty;
logic polarization_empty;
logic cordic_empty;
logic frontend_empty;
logic postproc_empty;

assign input_allowed = !commit_pending||frame_active;

assign s_axis_tready = input_allowed && pb_s_ready;
assign pb_s_valid    = s_axis_tvalid && input_allowed;
assign pb_m_ready =!pb_m_prev_valid ? 1'b1 : (x_conj_sready && y_conj_sready);
assign x_conj_svalid = pb_m_valid && pb_m_prev_valid && y_conj_sready;
assign y_conj_svalid = pb_m_valid && pb_m_prev_valid && x_conj_sready;

assign x_conj_slast  = pb_m_last;
assign cur_x_i = $signed(pb_m_data[15:0]);
assign cur_x_q = $signed(pb_m_data[31:16]);
assign cur_y_i = $signed(pb_m_data[47:32]);
assign cur_y_q = $signed(pb_m_data[63:48]);

assign y_conj_slast = pb_m_last;
assign prev_x_i = $signed(pb_m_prev_data[15:0]);
assign prev_x_q = $signed(pb_m_prev_data[31:16]);
assign prev_y_i = $signed(pb_m_prev_data[47:32]);
assign prev_y_q = $signed(pb_m_prev_data[63:48]);

assign x_conj_mready = pol_s_ready&&y_conj_mvalid;
assign y_conj_mready = pol_s_ready&&x_conj_mvalid;
assign pol_s_valid = x_conj_mvalid && y_conj_mvalid;
assign pol_s_last  = x_conj_mlast;

assign pol_m_ready = cordic_s_ready;

assign cordic_m_ready = unwrap_s_ready;

assign conj_pair_empty = !x_conj_mvalid&&!y_conj_mvalid;
assign polarization_empty = !pol_m_valid;
assign cordic_empty = (dbg_reserved_count=='0);
// Unwrap 输出为空，且 Spatial Diff 已交付结果并清除帧内历史。
assign postproc_empty = !unwrap_m_tvalid && spatial_empty;
assign frontend_empty =
    prev_pluse_empty &&
    conj_pair_empty &&
    polarization_empty;
assign pipeline_empty =
    frontend_empty &&
    cordic_empty &&
    postproc_empty;

prev_pulse_buffer #(
.DATA_W             (DATA_W),
.DEPTH              (RANGE_BINS)
)u_prev_plus_buffer(
//输入
.clk                 (clk            ),
.rst_n               (rst_n          ),
.s_valid             (pb_s_valid     ),
.s_last              (s_axis_tlast   ),
.s_data              (s_axis_tdata   ),
.s_ready             (pb_s_ready     ),
//输出
.m_valid             (pb_m_valid     ),
.m_ready             (pb_m_ready     ),
.m_previous_data     (pb_m_prev_data ),
.m_current_data      (pb_m_data      ),
.m_last              (pb_m_last      ),
.m_prev_valid        (pb_m_prev_valid),
.prev_pluse_empty    (prev_pluse_empty)
);

//conjx_mult
complex_conj_mult #(
.DATA_W(IQ_W)
)u_complex_conjx_mult(
.clk          (clk              ),
.rst_n        (rst_n            ),
.s_valid      (x_conj_svalid    ),
.s_last       (x_conj_slast     ),
.current_i    (cur_x_i          ),
.current_q    (cur_x_q          ),
.previous_i   (prev_x_i         ),
.previous_q   (prev_x_q         ),
.s_ready      (x_conj_sready    ),
.m_ready      (x_conj_mready    ),
.m_last       (x_conj_mlast     ),
.m_valid      (x_conj_mvalid    ),
.m_real       (x_conj_real      ),
.m_imag       (x_conj_imag      )
);

//conjy_mult
complex_conj_mult #(
.DATA_W(IQ_W)
)u_complex_conjy_mult(
.clk          (clk              ),
.rst_n        (rst_n            ),
.s_valid      (y_conj_svalid    ),
.s_last       (y_conj_slast     ),
.current_i    (cur_y_i          ),
.current_q    (cur_y_q          ),
.previous_i   (prev_y_i         ),
.previous_q   (prev_y_q         ),
.s_ready      (y_conj_sready    ),
.m_ready      (y_conj_mready    ),
.m_last       (y_conj_mlast     ),
.m_valid      (y_conj_mvalid    ),
.m_real       (y_conj_real      ),
.m_imag       (y_conj_imag      )
);

polarization_combine #(
.IN_W(2*IQ_W+1)
)polarization_combine (
.clk            (clk            ),
.rst_n          (rst_n          ),
.s_valid        (pol_s_valid    ),
.s_ready        (pol_s_ready    ),
.x_real         (x_conj_real    ),
.x_imag         (x_conj_imag    ),
.y_real         (y_conj_real    ),
.y_imag         (y_conj_imag    ),
.s_last         (pol_s_last     ),
.m_valid        (pol_m_valid    ),
.m_ready        (pol_m_ready    ),
.m_real         (pol_m_real     ),
.m_imag         (pol_m_imag     ),
.m_last         (pol_m_last     )
);

cordic_atan2_axis #(
.IN_W           (2*IQ_W+2),
.PHASE_W        (PHASE_W),
.LATENCY        (LATENCY),
.FIFO_DEPTH     (FIFO_DEPTH),
.CNT_W          (CNT_W)
)u_cordic_atan2_axis(
.clk                    (clk                ),
.rst_n                  (rst_n              ),

.s_valid                (pol_m_valid        ),                    
.s_ready                (cordic_s_ready     ),                    
.s_real                 (pol_m_real         ),                
.s_imag                 (pol_m_imag         ),                
.s_last                 (pol_m_last         ),                

.m_valid                (cordic_m_valid     ),                    
.m_ready                (cordic_m_ready     ),                    
.m_phase                (cordic_m_phase     ),                   
.m_last                 (cordic_m_last      ),                
.dbg_reserved_count     (dbg_reserved_count ),                         
.dbg_fifo_count         (dbg_fifo_count     )

);

phase_unwrap_axis #( 
)u_phase_unwrap_axis(
.clk                    (clk                ),
.rst_n                  (rst_n              ),
.s_axis_tvalid          (cordic_m_valid     ),
.s_axis_tready          (unwrap_s_ready     ),
.s_axis_tdata           (cordic_m_phase     ),
.s_axis_tlast           (cordic_m_last      ),
.m_axis_tvalid          (unwrap_m_tvalid    ),
.m_axis_tready          (unwrap_m_tready    ),
.m_axis_tdata           (unwrap_m_tdata     ),
.m_axis_tlast           (unwrap_m_tlast     )
);

sptial_diff #(
.UNWRAP_W  (UNWRAP_W),
.MAX_K        (MAX_K)
) u_spatial_diff (
.clk                        (clk            ),
.rst_n                      (rst_n          ),

.s_axis_tvalid              (unwrap_m_tvalid),
.s_axis_tdata               (unwrap_m_tdata ),
.s_axis_tlast               (unwrap_m_tlast ),
.s_axis_tready              (unwrap_m_tready),
.active_k                   (active_k       ),

.m_axis_tvalid              (m_axis_tvalid  ),
.m_axis_tdata               (m_axis_tdata   ),
.m_axis_tlast               (m_axis_tlast   ),
.m_axis_tready              (m_axis_tready  ),
.sptial_empty               (spatial_empty  )
);

wire input_fire = s_axis_tvalid && s_axis_tready;

always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        frame_active <= 1'b0;
    end
    else if (input_fire) begin
        if (s_axis_tlast)
            frame_active <= 1'b0;
        else
            frame_active <= 1'b1;
    end
end
endmodule
