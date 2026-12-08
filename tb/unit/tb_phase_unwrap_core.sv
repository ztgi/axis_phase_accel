`timescale 1ns/1ps

module tb_phase_unwrap_core;

    localparam int PHASE_W  = 16;
    localparam int UNWRAP_W = 32;
    localparam int CONST_W = PHASE_W+2;

    logic clk;
    logic rst_n;

    logic                           in_valid;
    logic signed [PHASE_W-1:0]      phase_in;
    logic                           in_last;

    logic                           out_valid;
    logic signed [UNWRAP_W-1:0]     phase_out;
    logic                           out_last;

    //============================================================
    // DUT
    //============================================================


    phase_unwrap_core #(
        .PHASE_W  (PHASE_W),
        .UNWRAP_W (UNWRAP_W)
    ) dut (
        .clk       (clk),
        .rst_n     (rst_n),

        .in_valid  (in_valid),
        .phase_in  (phase_in),
        .in_last   (in_last),

        .out_valid (out_valid),
        .phase_out (phase_out),
        .out_last  (out_last)
    );
    //============================================================
    // clk
    //============================================================
    initial clk = 0;
    always #5 clk = ~clk;

    //============================================================
    // Reference module
    //============================================================

    logic signed [PHASE_W-1:0]  ref_prev_raw;
    logic signed [UNWRAP_W-1:0] ref_unwrap;
    logic                       ref_need_init;

    localparam logic signed [CONST_W-1:0] REF_PI = (1<<<(PHASE_W-1));
    localparam logic signed [CONST_W-1:0] REF_TWO_PI= (1<<<PHASE_W);

    logic signed [UNWRAP_W-1:0] ref_output;

    task automatic ref_update(
      input logic signed [PHASE_W-1:0] phase,
      input logic signed last
    );
      logic signed [PHASE_W:0] delta;
      logic signed [CONST_W-1:0] delta_ext;
      logic signed [CONST_W-1:0]  delta_correct;

      begin
        if (ref_need_init) begin
          ref_unwrap = phase;
          ref_need_init = 0;
        end
        else begin
          delta = {phase[PHASE_W-1],phase} - {ref_prev_raw[PHASE_W-1],ref_prev_raw};
          delta_ext = {delta[PHASE_W],delta};
          if(delta_ext>REF_PI)  begin
            delta_correct = delta_ext - REF_TWO_PI;
          end else if(delta_ext<-REF_PI)  begin
            delta_correct = delta_ext + REF_TWO_PI;
          end else begin
            delta_correct = delta_ext;
          end
          ref_unwrap = ref_unwrap + delta_correct;
        end

        ref_prev_raw =  phase;
        if(last)
          ref_need_init = 1;
          ref_output = ref_unwrap;
      end
      
    endtask //ref_module
    //============================================================
    // compare
    //============================================================
    integer  error_count;
   
    always @(posedge clk)
    begin
     #1;

     if (out_valid) begin
       if(phase_out !== ref_output)
       begin
         $display("--------------------------");
         $display("ERROR");

         $$display("timr=%0t",$time);

         $display("DUT=%0d",phase_out);
         $display("REF - %0d",ref_output);
         $display("--------------------------");
         error_count++;
       end
       if(out_last !== in_last)
       begin
         $$display("ERROR LAST mismatch");
         error_count++;
       end
     end
    end

    //============================================================
    // Driver
    //============================================================

    task automatic send(
      input logic valid_i,
      input logic last_i,
      input logic signed [PHASE_W-1:0] phase_i
    );  begin
      @(negedge clk);

      in_valid = valid_i;
      in_last = last_i;
      phase_in = phase_i;

      if(valid_i)
        ref_update(
          phase_i,
          last_i
        );
    end
      
    endtask //automatic

    //============================================================
    // Test
    //============================================================

    integer i;

    initial begin
      error_count   = 0;
      in_valid      = 0;
      in_last       = 0;
      phase_in      = 0;

      ref_prev_raw  = 0;
      ref_unwrap    = 0;
      ref_need_init = 0;

    //============================================================
    // reset
    //============================================================
    rst_n           = 0;
    repeat(3)       @(posedge clk);
    rst_n           = 1;
    //--------------------------------------------------------
    // Directed test
    //--------------------------------------------------------

    send(1,0,16'sd8192);

    send(1,0,16'sd16384);

    send(1,0,16'sd28672);
    // +135 -> -135
    send(1,1,-16'sd28672);

     //--------------------------------------------------------
      // bubble
      //--------------------------------------------------------
      send(1,0,16'sd8192);
      send(1,0,16'sd16384);
      send(0,0,16'sd0);
      send(1,1,-16'sd28672);
      //--------------------------------------------------------
      // random test
      //--------------------------------------------------------
      repeat(200)
      begin
          send
          (
              $urandom_range(0,1),
              1'b0,
              $urandom_range(-30000,30000)
          );
      end
      //--------------------------------------------------------
      // finish
      //--------------------------------------------------------
      repeat(5)
          @(posedge clk);
      if(error_count==0)  begin
          $display("==============================");
          $display("ALL TEST PASS");
          $display("==============================");
      end
      else                begin
          $display("==============================");
          $display("TEST FAIL : %0d errors",
                   error_count);
          $display("==============================");
      end
      $finish;

    end
endmodule