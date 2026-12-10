module sptial_diff #( 
    parameter int UNWRAP_W  =32, 
    parameter int unsigned MAX_K = 8
) ( 
    input                           clk, 
    input                           rst_n, 
 
    //AXIS INPUT     
    input                           s_axis_tvalid, 
    input        [7:0]              active_k,
    input signed [UNWRAP_W-1:0]     s_axis_tdata, 
    input                           s_axis_tlast, 
    output                          s_axis_tready, 
 
    //AXIS OUTPUT 
    output                          m_axis_tvalid, 
    output signed [UNWRAP_W:0]      m_axis_tdata, 
    output                          m_axis_tlast, 
    input                           m_axis_tready,
    output                          sptial_empty
); 
 
localparam int COUNT_W = $clog2(MAX_K + 1);

logic signed [UNWRAP_W-1:0] hist [0:MAX_K-1];
logic [COUNT_W-1:0] hist_count;
logic in_fire;
logic k_valid;
logic valid_reg;
logic last_reg;
logic signed [UNWRAP_W:0] data_reg;

assign m_axis_tdata  = data_reg;
assign m_axis_tlast  = last_reg;
assign m_axis_tvalid = valid_reg;
assign s_axis_tready = rst_n && (!valid_reg || m_axis_tready);
assign in_fire       = s_axis_tvalid && s_axis_tready;
assign k_valid       = (active_k >= 8'd1) && (active_k <= MAX_K);

// 既没有待交付结果，也没有未结束的帧内历史或本拍新输入。
assign sptial_empty = !valid_reg && (hist_count == '0) && !in_fire;

always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        hist_count <= '0;
        valid_reg  <= 1'b0;
        last_reg   <= 1'b0;
        data_reg   <= '0;
        for (int i = 0; i < MAX_K; i++) begin
            hist[i] <= '0;
        end
    end else begin
        // 有反压时保留输出；合法 K 才允许索引历史数组。
        if (s_axis_tready) begin
            valid_reg <= 1'b0;
            if (in_fire && k_valid && (hist_count == active_k)) begin
                valid_reg <= 1'b1;
                last_reg  <= s_axis_tlast;
                data_reg  <= $signed({s_axis_tdata[UNWRAP_W-1], s_axis_tdata})
                           - $signed({hist[active_k - 8'd1][UNWRAP_W-1],
                                      hist[active_k - 8'd1]});
            end
        end

        // 历史只在非复位期间发生输入握手时更新。
        if (in_fire) begin
            if (s_axis_tlast) begin
                hist_count <= '0;
            end else if (k_valid) begin
                hist[0] <= s_axis_tdata;
                if (hist_count < active_k) begin
                    hist_count <= hist_count + 1'b1;
                end
                // 固定展开上界，K 仅控制需要更新的历史项。
                for (int i = 1; i < MAX_K; i++) begin
                    if (i < active_k) begin
                        hist[i] <= hist[i-1];
                    end
                end
            end
        end
    end
end
endmodule
