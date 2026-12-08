// Simulation-only mirror of rtl/top/axis_phase_datapath.sv.
// The RTL top currently omits the spatial_diff instance name, which XSim
// rejects during elaboration.  This harness preserves the datapath wiring and
// adds only the required instance name so transaction-level debug can run
// without modifying RTL.
module axis_phase_datapath_debug_dut #(
    parameter int RANGE_BINS = 1024,
    parameter int IQ_W       = 16,
    parameter int LATENCY    = 16,
    parameter int PHASE_W    = 16,
    parameter int FIFO_DEPTH = 32,
    parameter int CNT_W      = 6,
    parameter int UNWRAP_W   = 32,
    parameter int K          = 3,
    parameter int DATA_W     = 64
) (
    input  logic                      clk,
    input  logic                      rst_n,
    input  logic                      s_axis_tvalid,
    output logic                      s_axis_tready,
    input  logic [DATA_W-1:0]         s_axis_tdata,
    input  logic                      s_axis_tlast,
    output logic                      m_axis_tvalid,
    input  logic                      m_axis_tready,
    output logic signed [UNWRAP_W:0]  m_axis_tdata,
    output logic                      m_axis_tlast,
    output logic [CNT_W-1:0]          dbg_reserved_count,
    output logic [CNT_W-1:0]          dbg_fifo_count
);

    logic pb_m_valid, pb_m_prev_valid, pb_m_last, pb_m_ready;
    logic [DATA_W-1:0] pb_m_data, pb_m_prev_data;

    logic x_conj_svalid, x_conj_slast, x_conj_sready;
    logic x_conj_mready, x_conj_mlast, x_conj_mvalid;
    logic signed [IQ_W-1:0] cur_x_i, cur_x_q, prev_x_i, prev_x_q;
    logic signed [2*IQ_W:0] x_conj_real, x_conj_imag;

    logic y_conj_svalid, y_conj_slast, y_conj_sready;
    logic y_conj_mready, y_conj_mlast, y_conj_mvalid;
    logic signed [IQ_W-1:0] cur_y_i, cur_y_q, prev_y_i, prev_y_q;
    logic signed [2*IQ_W:0] y_conj_real, y_conj_imag;

    logic pol_s_valid, pol_s_ready, pol_s_last;
    logic pol_m_valid, pol_m_ready, pol_m_last;
    logic signed [2*IQ_W+1:0] pol_m_real, pol_m_imag;

    logic cordic_s_ready, cordic_m_valid, cordic_m_ready, cordic_m_last;
    logic signed [PHASE_W-1:0] cordic_m_phase;

    logic unwrap_s_ready, unwrap_m_tvalid, unwrap_m_tready, unwrap_m_tlast;
    logic signed [UNWRAP_W-1:0] unwrap_m_tdata;

    assign pb_m_ready    = !pb_m_prev_valid ? 1'b1
                                             : (x_conj_sready && y_conj_sready);
    assign x_conj_svalid = pb_m_valid && pb_m_prev_valid && y_conj_sready;
    assign y_conj_svalid = pb_m_valid && pb_m_prev_valid && x_conj_sready;

    assign x_conj_slast = pb_m_last;
    assign y_conj_slast = pb_m_last;
    assign cur_x_i      = $signed(pb_m_data[15:0]);
    assign cur_x_q      = $signed(pb_m_data[31:16]);
    assign cur_y_i      = $signed(pb_m_data[47:32]);
    assign cur_y_q      = $signed(pb_m_data[63:48]);
    assign prev_x_i     = $signed(pb_m_prev_data[15:0]);
    assign prev_x_q     = $signed(pb_m_prev_data[31:16]);
    assign prev_y_i     = $signed(pb_m_prev_data[47:32]);
    assign prev_y_q     = $signed(pb_m_prev_data[63:48]);

    assign x_conj_mready = pol_s_ready && y_conj_mvalid;
    assign y_conj_mready = pol_s_ready && x_conj_mvalid;
    assign pol_s_valid   = x_conj_mvalid && y_conj_mvalid;
    assign pol_s_last    = x_conj_mlast;
    assign pol_m_ready   = cordic_s_ready;
    assign cordic_m_ready = unwrap_s_ready;

    prev_pulse_buffer #(
        .DATA_W (DATA_W),
        .DEPTH  (RANGE_BINS)
    ) u_prev_plus_buffer (
        .clk             (clk),
        .rst_n           (rst_n),
        .s_valid         (s_axis_tvalid),
        .s_last          (s_axis_tlast),
        .s_data          (s_axis_tdata),
        .s_ready         (s_axis_tready),
        .m_valid         (pb_m_valid),
        .m_ready         (pb_m_ready),
        .m_previous_data (pb_m_prev_data),
        .m_current_data  (pb_m_data),
        .m_last          (pb_m_last),
        .m_prev_valid    (pb_m_prev_valid)
    );

    complex_conj_mult #(.DATA_W(IQ_W)) u_complex_conjx_mult (
        .clk        (clk), .rst_n(rst_n),
        .s_valid    (x_conj_svalid), .s_ready(x_conj_sready),
        .current_i  (cur_x_i), .current_q(cur_x_q),
        .previous_i (prev_x_i), .previous_q(prev_x_q),
        .s_last     (x_conj_slast),
        .m_valid    (x_conj_mvalid), .m_ready(x_conj_mready),
        .m_real     (x_conj_real), .m_imag(x_conj_imag),
        .m_last     (x_conj_mlast)
    );

    complex_conj_mult #(.DATA_W(IQ_W)) u_complex_conjy_mult (
        .clk        (clk), .rst_n(rst_n),
        .s_valid    (y_conj_svalid), .s_ready(y_conj_sready),
        .current_i  (cur_y_i), .current_q(cur_y_q),
        .previous_i (prev_y_i), .previous_q(prev_y_q),
        .s_last     (y_conj_slast),
        .m_valid    (y_conj_mvalid), .m_ready(y_conj_mready),
        .m_real     (y_conj_real), .m_imag(y_conj_imag),
        .m_last     (y_conj_mlast)
    );

    polarization_combine #(.IN_W(2*IQ_W+1)) u_polarization_combine (
        .clk     (clk), .rst_n(rst_n),
        .s_valid (pol_s_valid), .s_ready(pol_s_ready),
        .x_real  (x_conj_real), .x_imag(x_conj_imag),
        .y_real  (y_conj_real), .y_imag(y_conj_imag),
        .s_last  (pol_s_last),
        .m_valid (pol_m_valid), .m_ready(pol_m_ready),
        .m_real  (pol_m_real), .m_imag(pol_m_imag),
        .m_last  (pol_m_last)
    );

    cordic_atan2_axis #(
        .IN_W(2*IQ_W+2), .PHASE_W(PHASE_W), .LATENCY(LATENCY),
        .FIFO_DEPTH(FIFO_DEPTH), .CNT_W(CNT_W)
    ) u_cordic_atan2_axis (
        .clk(clk), .rst_n(rst_n),
        .s_valid(pol_m_valid), .s_ready(cordic_s_ready),
        .s_real(pol_m_real), .s_imag(pol_m_imag), .s_last(pol_m_last),
        .m_valid(cordic_m_valid), .m_ready(cordic_m_ready),
        .m_phase(cordic_m_phase), .m_last(cordic_m_last),
        .dbg_reserved_count(dbg_reserved_count),
        .dbg_fifo_count(dbg_fifo_count)
    );

    phase_unwrap_axis #(
        .PHASE_W(PHASE_W), .UNWRAP_W(UNWRAP_W)
    ) u_phase_unwrap_axis (
        .clk(clk), .rst_n(rst_n),
        .s_axis_tvalid(cordic_m_valid), .s_axis_tready(unwrap_s_ready),
        .s_axis_tdata(cordic_m_phase), .s_axis_tlast(cordic_m_last),
        .m_axis_tvalid(unwrap_m_tvalid), .m_axis_tready(unwrap_m_tready),
        .m_axis_tdata(unwrap_m_tdata), .m_axis_tlast(unwrap_m_tlast)
    );

    sptial_diff #(
        .UNWRAP_W(UNWRAP_W), .K(K)
    ) u_spatial_diff (
        .clk(clk), .rst_n(rst_n),
        .s_axis_tvalid(unwrap_m_tvalid), .s_axis_tready(unwrap_m_tready),
        .s_axis_tdata(unwrap_m_tdata), .s_axis_tlast(unwrap_m_tlast),
        .m_axis_tvalid(m_axis_tvalid), .m_axis_tready(m_axis_tready),
        .m_axis_tdata(m_axis_tdata), .m_axis_tlast(m_axis_tlast)
    );

endmodule
