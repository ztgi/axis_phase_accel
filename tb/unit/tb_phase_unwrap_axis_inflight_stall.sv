`timescale 1ns/1ps

// Focused diagnostic for the one-cycle phase_unwrap_core result sitting in
// front of the wrapper's one-entry output register.  This is intentionally
// separate from the functional unit test so the cycle-by-cycle transaction
// history is easy to read.
module tb_phase_unwrap_axis_inflight_stall;

    localparam int PHASE_W  = 16;
    localparam int UNWRAP_W = 32;

    logic clk;
    logic rst_n;

    logic                              s_axis_tvalid;
    logic                              s_axis_tready;
    logic signed [PHASE_W-1:0]         s_axis_tdata;
    logic                              s_axis_tlast;
    logic                              m_axis_tvalid;
    logic                              m_axis_tready;
    logic signed [UNWRAP_W-1:0]        m_axis_tdata;
    logic                              m_axis_tlast;

    int cycle;
    int input_count;
    int output_count;
    logic signed [UNWRAP_W-1:0] outputs [0:7];

    phase_unwrap_axis #(
        .PHASE_W  (PHASE_W),
        .UNWRAP_W (UNWRAP_W)
    ) dut (
        .clk            (clk),
        .rst_n          (rst_n),
        .s_axis_tvalid  (s_axis_tvalid),
        .s_axis_tready  (s_axis_tready),
        .s_axis_tdata   (s_axis_tdata),
        .s_axis_tlast   (s_axis_tlast),
        .m_axis_tvalid  (m_axis_tvalid),
        .m_axis_tready  (m_axis_tready),
        .m_axis_tdata   (m_axis_tdata),
        .m_axis_tlast   (m_axis_tlast)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // Capture the handshakes as seen immediately before the active edge, then
    // print registered core/wrapper state after nonblocking assignments settle.
    always @(posedge clk) begin : cycle_trace
        logic edge_s_valid;
        logic edge_s_ready;
        logic edge_in_fire;
        logic edge_core_in;
        logic edge_m_valid;
        logic edge_m_ready;
        logic edge_out_fire;
        logic signed [PHASE_W-1:0] edge_in_data;
        logic signed [UNWRAP_W-1:0] edge_out_data;

        edge_s_valid  = s_axis_tvalid;
        edge_s_ready  = s_axis_tready;
        edge_in_fire  = edge_s_valid && edge_s_ready;
        edge_core_in  = dut.core_valid;
        edge_m_valid  = m_axis_tvalid;
        edge_m_ready  = m_axis_tready;
        edge_out_fire = edge_m_valid && edge_m_ready;
        edge_in_data  = s_axis_tdata;
        edge_out_data = m_axis_tdata;

        if (rst_n) begin
            cycle = cycle + 1;
            if (edge_in_fire)
                input_count = input_count + 1;
            if (edge_out_fire) begin
                outputs[output_count] = edge_out_data;
                output_count = output_count + 1;
            end

            #1;
            $display("TRACE edge=%0d | EDGE: s_v=%0b s_r=%0b in_fire=%0b in_data=%0d core_in=%0b m_v=%0b m_r=%0b out_fire=%0b out_data=%0d | POST: core_out=%0b core_phase=%0d wrap_v=%0b wrap_data=%0d prev_raw=%0d unwrap_acc=%0d",
                     cycle,
                     edge_s_valid, edge_s_ready, edge_in_fire, $signed(edge_in_data), edge_core_in,
                     edge_m_valid, edge_m_ready, edge_out_fire, $signed(edge_out_data),
                     dut.out_valid, $signed(dut.phase_out),
                     dut.valid_reg, $signed(dut.phase_reg),
                     $signed(dut.u_phase_unwrap.prev_raw_phase),
                     $signed(dut.u_phase_unwrap.unwrap_phase_reg));
        end
    end

    task automatic reset_dut;
    begin
        @(negedge clk);
        rst_n          = 1'b0;
        s_axis_tvalid  = 1'b0;
        s_axis_tdata   = '0;
        s_axis_tlast   = 1'b0;
        m_axis_tready  = 1'b0;
        repeat (3) @(posedge clk);
        @(negedge clk);
        cycle        = 0;
        input_count  = 0;
        output_count = 0;
        rst_n        = 1'b1;
    end
    endtask

    task automatic drive_beat(input logic signed [PHASE_W-1:0] data);
    begin
        @(negedge clk);
        s_axis_tvalid = 1'b1;
        s_axis_tdata  = data;
        s_axis_tlast  = 1'b0;
    end
    endtask

    initial begin
        rst_n          = 1'b0;
        s_axis_tvalid  = 1'b0;
        s_axis_tdata   = '0;
        s_axis_tlast   = 1'b0;
        m_axis_tready  = 1'b0;
        cycle          = 0;
        input_count    = 0;
        output_count   = 0;

        // ------------------------------------------------------------
        // Control: A/B/C are back-to-back and ready remains asserted.
        // ------------------------------------------------------------
        reset_dut();
        $display("\n=== CONTROL: READY ALWAYS HIGH ===");
        m_axis_tready = 1'b1;
        drive_beat(16'sd1000); // A
        drive_beat(16'sd2000); // B
        drive_beat(16'sd3000); // C
        @(negedge clk);
        s_axis_tvalid = 1'b0;
        s_axis_tdata  = '0;
        repeat (4) @(posedge clk);
        #1;
        $display("CONTROL_SUMMARY inputs=%0d outputs=%0d values=%0d,%0d,%0d",
                 input_count, output_count,
                 $signed(outputs[0]), $signed(outputs[1]), $signed(outputs[2]));

        // ------------------------------------------------------------
        // Reproducer:
        //   edge 1: A fires into core
        //   before edge 2: present B and suddenly deassert downstream ready
        //   edge 2: B still fires because wrapper was empty; wrapper captures A
        //           while the core produces B
        //   following stalled edge: wrapper cannot capture B
        // ------------------------------------------------------------
        reset_dut();
        $display("\n=== REPRO: B IN FLIGHT WHEN BACKPRESSURE ARRIVES ===");
        m_axis_tready = 1'b1;

        drive_beat(16'sd1000); // A fires at edge 1

        @(negedge clk);
        s_axis_tvalid = 1'b1;
        s_axis_tdata  = 16'sd2000; // B
        m_axis_tready = 1'b0;      // sudden backpressure before edge 2

        @(negedge clk);
        s_axis_tvalid = 1'b1;
        s_axis_tdata  = 16'sd3000; // C remains held until ready returns

        repeat (3) @(posedge clk);
        @(negedge clk);
        m_axis_tready = 1'b1;

        // C fires on the next edge. Remove it only after that handshake.
        @(posedge clk);
        @(negedge clk);
        s_axis_tvalid = 1'b0;
        s_axis_tdata  = '0;

        repeat (4) @(posedge clk);
        #1;
        $display("REPRO_SUMMARY inputs=%0d outputs=%0d values=%0d,%0d",
                 input_count, output_count,
                 $signed(outputs[0]), $signed(outputs[1]));

        if (input_count == 3 && output_count == 2 &&
            $signed(outputs[0]) == 1000 && $signed(outputs[1]) == 3000)
            $display("PROVED: B was accepted and updated core state, but never fired at the output");
        else
            $display("UNEXPECTED: reproducer did not match the predicted lost-B signature");

        $finish;
    end

endmodule
