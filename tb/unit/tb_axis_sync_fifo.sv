`timescale 1ps/1ps
module tb_axis_sync_fifo;
    localparam int DATA_W   = 32;
    localparam int DEPTH    = 8;
    logic               clk;
    logic               rst_n;
    //Testbench 驱动 DUT 的输出
    logic               s_valid;
    logic               s_last;
    logic [DATA_W-1:0]  s_data;
    logic               m_ready;
    //DUT 返回给 testbench 的输出
    logic               s_ready;
    logic               m_valid;
    logic               m_last;
    logic [DATA_W-1:0]  m_data;axis_sync_fifo #(
    .DATA_W(DATA_W),
    .DEPTH(DEPTH)
)dut(
    .clk        (clk    ),
    .rst_n      (rst_n  ),
    .s_last     (s_last ),
    .s_valid    (s_valid),
    .s_ready    (s_ready),
    .s_data     (s_data ),
    .m_last     (m_last ),
    .m_valid    (m_valid),
    .m_ready    (m_ready),
    .m_data     (m_data )
);
initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
end
initial begin
    //复位检查
    rst_n = 1'b0;
    s_valid = 1'b0;
    s_last = 1'b0;
    s_data = '0;
    m_ready = 1'b0;
    repeat(3) @(posedge clk);
    //测试一: 复位检查
    @(negedge clk);
    rst_n = 1'b1;
    @(posedge clk);
    #1;
    if((m_valid!==1'b0)||(s_ready!==1'b1)) begin
        $display("error:Reset Check Failed: m_valid=%b,s_ready=%b",m_valid,s_ready);
    end else begin
        $display("Pass Reset Check");
    end
    //测试二：输入检查
    s_valid = 1'b1;    
    s_last  = 1'b1;
    s_data  = 32'hA5A5_0001;
    m_ready = 1'b0;
    @(posedge clk);
    
    @(negedge clk);
    s_valid = 1'b0;
    s_last  = 1'b0;
    s_data  = '0;
    if((m_valid!==1'b1)||(m_data!==32'hA5A5_0001)||(m_last!==1'b1)) 
    begin
        $display("error:Infire Check Failed: m_valid=%b,m_data=%h,m_last=%b",m_valid,m_data,m_last);
    end else begin
        $display("Pass Infire Check");
    end
    //测试三：反压检查
    m_ready = 1'b0;
    repeat(3)   begin
        @(negedge clk);
        if((m_valid!==1'b1)||(m_data!==32'hA5A5_0001)||(m_last!==1'b1))
        begin
            $display("error:Stall Check Failed: m_valid=%b,m_data=%h,m_last=%b",m_valid,m_data,m_last);
        end else begin
            $display("Pass Stall Check");
        end
    end
    //测试四：输出检查
    m_ready = 1'b1;
    @(posedge clk);
    @(negedge clk);
    m_ready = 1'b0;
    if((m_valid!==1'b0)||(s_ready!== 1'b1)) begin
        $display("error:Outfire Check Failed: m_valid=%b,s_ready=%b",m_valid,s_ready);
    end else begin
        $display("Pass Outfire Check");
    end
    
    // 测试五：连续写满 FIFO    m_ready = 1'b0;
    for (int i = 0; i < DEPTH; i++) begin
        @(negedge clk);
        s_valid = 1'b1;
        s_data  = 32'h1000_0000 + i;
        s_last  = (i == DEPTH-1);
        @(posedge clk);  // 每次发生一次 in_fire
    end
    @(negedge clk);
    s_valid = 1'b0;
    s_data  = '0;
    s_last  = 1'b0;
    if ((s_ready !== 1'b0) || (m_valid !== 1'b1)) begin
        $display("ERROR: FIFO Full Check Failed: s_ready=%b, m_valid=%b",s_ready, m_valid);
    end else begin
        $display("PASS: FIFO Full Check");
    end
    repeat(2) @(posedge clk);
    $finish;
end
endmodule