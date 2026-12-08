module sptial_diff #( 
    parameter int UNWRAP_W  =32, 
    parameter int K         = 3 
) ( 
    input                           clk, 
    input                           rst_n, 
 
    //AXIS INPUT     
    input                           s_axis_tvalid, 
    input signed [UNWRAP_W-1:0]     s_axis_tdata, 
    input                           s_axis_tlast, 
    output                          s_axis_tready, 
 
    //AXIS OUTPUT 
    output                          m_axis_tvalid, 
    output signed [UNWRAP_W:0]      m_axis_tdata, 
    output                          m_axis_tlast, 
    input                           m_axis_tready 
); 
 
localparam int COUNT_W = $clog2(K+1); 
 
logic signed  [UNWRAP_W-1:0]  hist [0:K-1]; 
logic   [COUNT_W-1:0]   hist_count; 
logic   in_fire; 
logic   out_fire; 
 
logic   valid_reg; 
logic   last_reg; 
logic signed [UNWRAP_W:0] data_reg; 
 
assign m_axis_tdata = data_reg; 
assign m_axis_tlast = last_reg; 
assign m_axis_tvalid= valid_reg; 
assign s_axis_tready= !valid_reg||m_axis_tready; 
assign in_fire      = s_axis_tvalid&&s_axis_tready; 
assign out_fire     = m_axis_tvalid&&m_axis_tready; 
 
always_ff @(posedge clk or negedge rst_n)   begin 
    if(!rst_n)  begin 
        hist_count  <= '0; 
        valid_reg   <= 1'b0; 
        last_reg    <= 1'b0; 
        data_reg    <= '0; 
        for(int i = 0; i<K;i++) begin 
            hist[i] <= '0; 
        end 
    end 
    //========================
    // output elastic register
    //========================
    if(s_axis_tready)  begin 
        
        valid_reg <= 1'b0; 
        if(hist_count==K&&in_fire)  begin 
            valid_reg   <= 1'b1; 
            data_reg    <= $signed({s_axis_tdata[UNWRAP_W-1],s_axis_tdata}) - $signed({hist[K-1][UNWRAP_W-1],hist[K-1]}); 
            last_reg    <= s_axis_tlast; 
        end 
    end     
    //========================
    // algorithm state
    //========================
    if(in_fire) begin 
        if(s_axis_tlast) begin 
            hist_count <= '0; 
        end else begin 
            hist[0]    <= s_axis_tdata;  
            if(hist_count<K) begin 
                hist_count <= hist_count + 1'b1; 
            end  
            for (int i=1;i<K;i++) begin 
                hist[i]    <= hist[i-1]; 
            end 
        end 
    end 
     
end 
endmodule