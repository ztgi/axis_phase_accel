module axis_phase_accel_top #(
    parameter int unsigned MAX_K = 8,
    parameter logic [7:0] DEFAULT_K = 8'd2
) (
    input  logic        ACLK,
    input  logic        ARESETN,

    input  logic [31:0] S_AXI_AWADDR,
    input  logic        S_AXI_AWVALID,
    output logic        S_AXI_AWREADY,
    input  logic [31:0] S_AXI_WDATA,
    input  logic [3:0]  S_AXI_WSTRB,
    input  logic        S_AXI_WVALID,
    output logic        S_AXI_WREADY,
    output logic [1:0]  S_AXI_BRESP,
    output logic        S_AXI_BVALID,
    input  logic        S_AXI_BREADY,
    input  logic [31:0] S_AXI_ARADDR,
    input  logic        S_AXI_ARVALID,
    output logic        S_AXI_ARREADY,
    output logic [31:0] S_AXI_RDATA,
    output logic [1:0]  S_AXI_RRESP,
    output logic        S_AXI_RVALID,
    input  logic        S_AXI_RREADY,

    input  logic [63:0] s_axis_tdata,
    input  logic        s_axis_tvalid,
    input  logic        s_axis_tlast,
    output logic        s_axis_tready,
    output logic signed [32:0] m_axis_tdata,
    output logic        m_axis_tvalid,
    output logic        m_axis_tlast,
    input  logic        m_axis_tready,

    // 外部任务控制器也使用 ACLK 和 ARESETN。
    input  logic        busy,
    output logic        start_pulse
);

    logic [7:0] active_k;
    logic       commit_pending;
    logic       pipeline_empty;

    axi_lite_regs #(
        .MAX_K     (MAX_K),
        .DEFAULT_K (DEFAULT_K)
    ) u_regs (
        .ACLK, .ARESETN,
        .S_AXI_AWADDR, .S_AXI_AWVALID, .S_AXI_AWREADY,
        .S_AXI_WDATA,  .S_AXI_WSTRB,   .S_AXI_WVALID, .S_AXI_WREADY,
        .S_AXI_BRESP,  .S_AXI_BVALID,  .S_AXI_BREADY,
        .S_AXI_ARADDR, .S_AXI_ARVALID, .S_AXI_ARREADY,
        .S_AXI_RDATA,  .S_AXI_RRESP,   .S_AXI_RVALID, .S_AXI_RREADY,
        .busy, .start_pulse,
        .commit_pending, .pipeline_empty, .active_k
    );

    // 数据通路与 AXI-Lite 同域，并共享 K 的容量上限。
    axis_phase_datapath #(
        .MAX_K (MAX_K)
    ) u_datapath (
        .clk   (ACLK),
        .rst_n (ARESETN),
        .s_axis_tvalid, .s_axis_tready, .s_axis_tdata, .s_axis_tlast,
        .m_axis_tvalid, .m_axis_tready, .m_axis_tdata, .m_axis_tlast,
        .commit_pending, .pipeline_empty, .active_k,
        .dbg_reserved_count (),
        .dbg_fifo_count     ()
    );

endmodule
