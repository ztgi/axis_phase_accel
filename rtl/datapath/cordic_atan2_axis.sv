module cordic_atan2_axis #(
    parameter int IN_W       = 34,
    parameter int PHASE_W    = 16,
    parameter int LATENCY    = 16,
    parameter int FIFO_DEPTH = 32,
    parameter int CNT_W       = 6
)(
    input  logic clk,
    input  logic rst_n,

    input  logic                    s_valid,
    output logic                    s_ready,
    input  logic signed [IN_W-1:0]  s_real,
    input  logic signed [IN_W-1:0]  s_imag,
    input  logic                    s_last,

    output logic                    m_valid,
    input  logic                    m_ready,
    output logic signed [PHASE_W-1:0] m_phase,
    output logic                    m_last,
    output logic        [CNT_W-1:0] dbg_reserved_count,
    output logic        [CNT_W-1:0] dbg_fifo_count

);

    //============================================================
    // 1. Parameters
    //============================================================


    localparam int PTR_W =
        (FIFO_DEPTH <= 1) ? 1 : $clog2(FIFO_DEPTH);


    //============================================================
    // 2. Internal signals
    //============================================================

    // Input / output transaction
    logic in_fire;

    // FIFO transaction
    logic fifo_push;
    logic fifo_pop;

    logic fifo_empty;
    logic fifo_full;

    logic [CNT_W-1:0] fifo_count;
    logic [CNT_W-1:0] reserved_count;

    logic credit_full;

    // FIFO pointer
    logic [PTR_W-1:0] rd_ptr;
    logic [PTR_W-1:0] wr_ptr;

    // {last, phase}
    logic [PHASE_W:0] fifo_mem [0:FIFO_DEPTH-1];


    //============================================================
    // 3. CORDIC core signals
    //============================================================
    logic                      core_s_valid;
    logic                      core_valid;
    logic                      core_last;
    logic signed [PHASE_W-1:0] core_phase;


    //============================================================
    // 4. Handshake / credit control
    //============================================================

    assign fifo_empty  = (fifo_count == 0);
    assign fifo_full   = (fifo_count == FIFO_DEPTH);

    assign m_valid = !fifo_empty;

    // FIFO真正读出一笔
    assign fifo_pop = m_valid && m_ready;

    // 整个 CORDIC + FIFO 的 credit 是否全部占用
    assign credit_full =
        (reserved_count == FIFO_DEPTH);

    // credit满，但本拍正好出去一笔，也可以继续接
    assign s_ready =
        !credit_full || fifo_pop;

    // 输入真正被wrapper接收
    assign in_fire = s_valid && s_ready;

    // 只有握手成功的数据才能进入CORDIC
    assign core_s_valid = in_fire;

    // CORDIC结果真正写入FIFO
    assign fifo_push =
        core_valid && (!fifo_full || fifo_pop);
    //dbg
    assign dbg_fifo_count = fifo_count;
    assign dbg_reserved_count = reserved_count;


    //============================================================
    // 5. FIFO output
    //============================================================

    assign {m_last, m_phase} = fifo_mem[rd_ptr];


    //============================================================
    // 6. CORDIC core
    //============================================================

    cordic_atan2_core #(
        .IN_W     (IN_W),
        .PHASE_W  (PHASE_W),
        .LATENCY  (LATENCY)
    ) u_cordic (
        .clk       (clk),
        .rst_n     (rst_n),

        .s_valid   (core_s_valid),
        .s_real    (s_real),
        .s_imag    (s_imag),
        .s_last    (s_last),

        .m_valid   (core_valid),
        .m_phase   (core_phase),
        .m_last    (core_last)
    );


    //============================================================
    // 7. FIFO write pointer + memory
    //============================================================

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_ptr <= '0;
        end
        else if (fifo_push) begin

            fifo_mem[wr_ptr] <= {core_last, core_phase};

            if (wr_ptr == FIFO_DEPTH-1)
                wr_ptr <= '0;
            else
                wr_ptr <= wr_ptr + 1'b1;
        end
    end


    //============================================================
    // 8. FIFO read pointer
    //============================================================

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_ptr <= '0;
        end
        else if (fifo_pop) begin

            if (rd_ptr == FIFO_DEPTH-1)
                rd_ptr <= '0;
            else
                rd_ptr <= rd_ptr + 1'b1;
        end
    end


    //============================================================
    // 9. FIFO count
    //============================================================

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fifo_count <= '0;
        end
        else begin
            case ({fifo_push, fifo_pop})

                2'b10:
                    fifo_count <= fifo_count + 1'b1;

                2'b01:
                    fifo_count <= fifo_count - 1'b1;

                default:
                    fifo_count <= fifo_count;
            endcase
        end
    end


    //============================================================
    // 10. Reserved credit count
    //============================================================

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            reserved_count <= '0;
        end
        else begin
            case ({in_fire, fifo_pop})

                2'b10:
                    reserved_count <= reserved_count + 1'b1;

                2'b01:
                    reserved_count <= reserved_count - 1'b1;

                default:
                    reserved_count <= reserved_count;
            endcase
        end
    end

endmodule