module axi_lite_regs#(
    parameter int unsigned MAX_K = 8,
    parameter logic [7:0] DEFAULT_K = 8'd2
) (
    input  logic        ACLK,
    input  logic        ARESETN,

    // AXI-Lite 写地址通道：地址为模块内寄存器偏移
    input  logic [31:0] S_AXI_AWADDR,
    input  logic        S_AXI_AWVALID,
    output logic        S_AXI_AWREADY,

    // AXI-Lite 写数据通道
    input  logic [31:0] S_AXI_WDATA,
    input  logic [3:0]  S_AXI_WSTRB,
    input  logic        S_AXI_WVALID,
    output logic        S_AXI_WREADY,

    // AXI-Lite 写响应通道
    output logic [1:0]  S_AXI_BRESP,
    output logic        S_AXI_BVALID,
    input  logic        S_AXI_BREADY,

    // AXI-Lite 读地址通道：地址为模块内寄存器偏移
    input  logic [31:0] S_AXI_ARADDR,
    input  logic        S_AXI_ARVALID,
    output logic        S_AXI_ARREADY,

    // AXI-Lite 读数据及响应通道
    output logic [31:0] S_AXI_RDATA,
    output logic [1:0]  S_AXI_RRESP,
    output logic        S_AXI_RVALID,
    input  logic        S_AXI_RREADY,

    // 来自控制模块的任务运行状态
    input  logic        busy,
    input  logic        pipeline_empty,

    // 启动命令：写 CTRL[0]=1 后产生一个时钟周期的脉冲
    output logic        start_pulse,

    //提交已接受，数据通路用它阻止下一帧进入。
    output logic        commit_pending,
    // 当前生效的配置，供数据通路使用
    output logic [7:0]  active_k
);

    // ============================================================
    // 寄存器地址与响应编码
    //
    // 地址    寄存器      读                  写
    // 0x00    CTRL        SLVERR              bit0: START
    //                                        bit1: COMMIT
    // 0x04    STATUS      状态字              SLVERR
    // 0x08    SHADOW_K    待提交配置          更新低 8 位
    // 0x0C    ACTIVE_K    当前生效配置        SLVERR
    // 0x10    CLEAR_ERROR SLVERR           W1C清除错误
    // CTRL 为命令寄存器，写 1 触发，写 0 无操作。
    // CTRL 和 SHADOW_K 的有效数据均位于第 0 字节，
    // 因此只有 WSTRB[0]=1 时才执行对应操作。
    // ============================================================

    localparam logic [31:0] ADDR_CTRL     = 32'h0000_0000;
    localparam logic [31:0] ADDR_STATUS   = 32'h0000_0004;
    localparam logic [31:0] ADDR_SHADOW_K = 32'h0000_0008;
    localparam logic [31:0] ADDR_ACTIVE_K = 32'h0000_000C;
    localparam logic [31:0] ADDR_CLEAR_ERROR = 32'h0000_0010;

    localparam logic [1:0] RESP_OKAY   = 2'b00;
    localparam logic [1:0] RESP_SLVERR = 2'b10;


    // ============================================================
    // AXI-Lite 通道缓存
    // AW 和 W 独立握手，可按任意先后顺序到达。
    // 本模块最多缓存一组写事务和一个读响应。
    // commit_pulse	脉冲	PS 发出 COMMIT 命令
    // commit_pending	状态	硬件已经接受请求，但还没真正应用
    // commit_apply	条件事件	到达安全时机，真正应用新配置
    // ============================================================

    logic [31:0] awaddr_reg;
    logic        aw_pending;

    logic [31:0] wdata_reg;
    logic [3:0]  wstrb_reg;
    logic        w_pending;

    logic [1:0]  bresp_reg;
    logic        bvalid_reg;

    logic [31:0] rdata_reg;
    logic [1:0]  rresp_reg;
    logic        rvalid_reg;

    // 配置与提交状态
    logic [7:0] shadow_k;
    logic [7:0] commit_k_reg;

    logic       commit_pulse;
    logic       commit_done;
    logic       commit_overrun;
    logic       commit_error;
    logic       clear_commit_error;

    wire        aw_fire;
    wire        w_fire;
    wire        b_fire;
    wire        ar_fire;
    wire        r_fire;
    wire        write_pair_ready;
    wire        wr_ctrl;
    wire        wr_clear_error;

    wire        commit_safe;
    wire        commit_accept;
    wire        commit_reject;
    wire        commit_reject_cfg;
    wire        commit_apply;
    wire        k_valid;
    wire [31:0] status_word;

    // ============================================================
    // AXI-Lite 输出及握手条件
    // ============================================================

    // 写响应未被接收时，不接收下一笔写事务。
    assign S_AXI_AWREADY = !aw_pending && !bvalid_reg;
    assign S_AXI_WREADY  = !w_pending  && !bvalid_reg;

    assign S_AXI_BVALID = bvalid_reg;
    assign S_AXI_BRESP  = bresp_reg;

    // 读响应未被接收时，不接收下一个读地址。
    assign S_AXI_ARREADY = !rvalid_reg;

    assign S_AXI_RVALID = rvalid_reg;
    assign S_AXI_RDATA  = rdata_reg;
    assign S_AXI_RRESP  = rresp_reg;

    assign aw_fire = S_AXI_AWVALID && S_AXI_AWREADY;
    assign w_fire  = S_AXI_WVALID  && S_AXI_WREADY;
    assign b_fire  = S_AXI_BVALID  && S_AXI_BREADY;
    assign ar_fire = S_AXI_ARVALID && S_AXI_ARREADY;
    assign r_fire  = S_AXI_RVALID  && S_AXI_RREADY;

    // 地址和数据都已缓存，才执行一次寄存器写操作。
    assign write_pair_ready = aw_pending && w_pending;

    // 完整比较偏移地址，避免每隔 0x40 重复映射。
    assign wr_ctrl = write_pair_ready &&
                     (awaddr_reg == ADDR_CTRL);
    assign wr_clear_error = write_pair_ready && (wstrb_reg[0]==1'b1) && (wdata_reg[0]==1'b1) &&
                     (awaddr_reg == ADDR_CLEAR_ERROR);

    // ============================================================
    // 写地址缓存
    // ============================================================

    always_ff @(posedge ACLK or negedge ARESETN) begin
        if (!ARESETN) begin
            awaddr_reg <= '0;
            aw_pending <= 1'b0;
        end
        else if (aw_fire) begin
            awaddr_reg <= S_AXI_AWADDR;
            aw_pending <= 1'b1;
        end
        else if (write_pair_ready) begin
            // 当前写事务已执行，释放地址缓存。
            aw_pending <= 1'b0;
        end
    end

    // ============================================================
    // 写数据缓存
    // ============================================================

    always_ff @(posedge ACLK or negedge ARESETN) begin
        if (!ARESETN) begin
            wdata_reg <= '0;
            wstrb_reg <= '0;
            w_pending <= 1'b0;
        end
        else if (w_fire) begin
            wdata_reg <= S_AXI_WDATA;
            wstrb_reg <= S_AXI_WSTRB;
            w_pending <= 1'b1;
        end
        else if (write_pair_ready) begin
            // 当前写事务已执行，释放数据缓存。
            w_pending <= 1'b0;
        end
    end

    // ============================================================
    // 写响应
    // BVALID 拉高后保持，直到主机通过 BREADY 接收。
    // 等待期间 BRESP 保持不变。
    // ============================================================

    always_ff @(posedge ACLK or negedge ARESETN) begin
        if (!ARESETN) begin
            bvalid_reg <= 1'b0;
            bresp_reg  <= RESP_OKAY;
        end
        else if (write_pair_ready) begin
            bvalid_reg <= 1'b1;

            case (awaddr_reg)
                ADDR_CTRL,
                ADDR_SHADOW_K,
                ADDR_CLEAR_ERROR:
                    bresp_reg <= RESP_OKAY;

                default:
                    bresp_reg <= RESP_SLVERR;
            endcase
        end
        else if (b_fire) begin
            bvalid_reg <= 1'b0;
        end
    end

    // ============================================================
    // SHADOW_K：软件可随时修改的待提交配置
    // 修改此寄存器不会直接改变 ACTIVE_K。
    // ============================================================

    always_ff @(posedge ACLK or negedge ARESETN) begin
        if (!ARESETN) begin
            shadow_k <= DEFAULT_K;
        end
        else if (write_pair_ready &&
                 wstrb_reg[0] &&
                 (awaddr_reg == ADDR_SHADOW_K)) begin
            shadow_k <= wdata_reg[7:0];
        end
    end

    // ============================================================
    // CTRL 命令脉冲
    // 每次有效写产生一个周期的脉冲。
    // START 和 COMMIT 可以由同一次写同时触发。
    // ============================================================

    always_ff @(posedge ACLK or negedge ARESETN) begin
        if (!ARESETN) begin
            start_pulse  <= 1'b0;
            commit_pulse <= 1'b0;
            clear_commit_error <= 1'b0;
        end
        else begin
            // 默认清零，使输出保持单周期脉冲。
            start_pulse  <= 1'b0;
            commit_pulse <= 1'b0;
            clear_commit_error <= 1'b0;
            if (wr_ctrl && wstrb_reg[0]) begin
                start_pulse  <= wdata_reg[0];
                commit_pulse <= wdata_reg[1];
            end
            if(wr_clear_error)  begin
                clear_commit_error <= 1'b1;
            end
        end
    end

    // ============================================================
    // 配置提交条件
    //
    // 没有待处理提交：接收新 COMMIT，并保存 SHADOW_K 快照。
    // 已有待处理提交：拒绝新 COMMIT，并置位 overrun。
    //
    // 只有任务空闲且整个流水线排空，才应用保存的配置。
    // busy 应由上层及时反映任务启动和运行状态。
    // ============================================================


    // K 的寄存器接口为 8 位，复位配置也必须落在合法范围内。
    if (MAX_K < 1 || MAX_K > 255 ||
        DEFAULT_K == 8'd0 || DEFAULT_K > MAX_K) begin : g_invalid_k_config
        initial $fatal(1, "Require 1 <= DEFAULT_K <= MAX_K <= 255");
    end

    assign k_valid = (shadow_k >= 8'd1) && (shadow_k <= MAX_K);
    assign commit_safe = !busy && pipeline_empty;

    assign commit_accept = commit_pulse && !commit_pending&&k_valid;
    
    assign commit_reject = commit_pulse &&  commit_pending;
    assign commit_reject_cfg = commit_pulse && !commit_pending && !k_valid;
    assign commit_apply  = commit_pending && commit_safe;

    // ============================================================
    // 配置提交状态及 ACTIVE_K 更新
    //
    // done：提交完成后保持为 1，下次接受提交时清零。
    // overrun：重复提交被拒绝后保持为 1，
    //          下次接受提交时清零。
    //
    // 若应用旧提交与拒绝新提交发生在同一周期，
    // 则旧配置正常生效，同时置位 done 和 overrun。
    // ============================================================

    always_ff @(posedge ACLK or negedge ARESETN) begin
        if (!ARESETN) begin
            active_k       <= DEFAULT_K;
            commit_k_reg   <= DEFAULT_K;
            commit_pending <= 1'b0;
            commit_done    <= 1'b0;
            commit_overrun <= 1'b0;
            commit_error   <= 1'b0;
        end
        else begin
            if (commit_accept) begin
                // 固定本次提交的配置，后续修改 SHADOW_K
                // 不会影响已经排队的提交。
                commit_k_reg   <= shadow_k;
                commit_pending <= 1'b1;
                commit_done    <= 1'b0;
                commit_overrun <= 1'b0;
                commit_error   <= 1'b0;
            end
            else begin
                if (commit_apply) begin
                    active_k       <= commit_k_reg;
                    commit_pending <= 1'b0;
                    commit_done    <= 1'b1;
                end

                if (commit_reject) begin
                    // 保留旧提交，不覆盖 commit_k_reg。
                    commit_overrun <= 1'b1;
                end

                if(commit_reject_cfg) begin
                    commit_error <= 1'b1;
                end else if(clear_commit_error) begin
                    commit_error <= 1'b0;
                end
            end
        end
    end

    // STATUS 位定义：
    // bit 0：busy
    // bit 1：commit_pending
    // bit 2：commit_done
    // bit 3：commit_overrun
    // bit 4: commit_error
    // bit 31:5：保留，读回 0
    assign status_word = {
        27'b0,
        commit_error,
        commit_overrun,
        commit_done,
        commit_pending,
        busy
    };

    // ============================================================
    // 读数据与响应
    // 读地址握手时对寄存器取样。
    // 等待主机接收期间，RDATA/RRESP/RVALID 保持稳定。
    // ============================================================

    always_ff @(posedge ACLK or negedge ARESETN) begin
        if (!ARESETN) begin
            rdata_reg  <= '0;
            rresp_reg  <= RESP_OKAY;
            rvalid_reg <= 1'b0;
        end
        else if (ar_fire) begin
            rvalid_reg <= 1'b1;

            case (S_AXI_ARADDR)
                ADDR_STATUS: begin
                    rdata_reg <= status_word;
                    rresp_reg <= RESP_OKAY;
                end

                ADDR_SHADOW_K: begin
                    rdata_reg <= {24'b0, shadow_k};
                    rresp_reg <= RESP_OKAY;
                end

                ADDR_ACTIVE_K: begin
                    rdata_reg <= {24'b0, active_k};
                    rresp_reg <= RESP_OKAY;
                end

                default: begin
                    // CTRL 不支持读；未定义地址也返回错误。
                    rdata_reg <= '0;
                    rresp_reg <= RESP_SLVERR;
                end
            endcase
        end
        else if (r_fire) begin
            rvalid_reg <= 1'b0;
        end
    end

endmodule
