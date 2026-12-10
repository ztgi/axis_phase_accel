`timescale 1ns/1ps

module tb_spatial_diff();

    parameter int UNWRAP_W  =32;
    parameter int K         = 3;
    
    localparam int COUNT_W  = $clog2(K+1);

    logic                          clk;                 
    logic                          rst_n;                   
    //AXIS INPUT    
    logic                          s_axis_tvalid;                   
    logic signed [UNWRAP_W-1:0]    s_axis_tdata;                    
    logic                          s_axis_tlast;                    
    logic                          s_axis_tready;                   
    //AXIS OUTPUT
    logic                          m_axis_tvalid;                   
    logic signed [UNWRAP_W:0]      m_axis_tdata;                    
    logic                          m_axis_tlast;                    
    logic                          m_axis_tready;      
    int                            error_count;          

    //============================================================
    // Reference model state
    //============================================================
    logic        [COUNT_W-1:0]  ref_hist_count;
    logic signed [UNWRAP_W-1:0] ref_hist [0:K-1];

    //============================================================
    // Expected queue
    //
    // 每发生一次 in_fire：
    //     reference model 算出 expected
    //     push_back()
    //
    // 每发生一次 out_fire：
    //     pop_front()
    //     和 DUT 比较
    //============================================================
    logic signed [UNWRAP_W:0] exp_data_q[$];
    logic                     exp_last_q[$];
    longint unsigned          exp_cycle_q[$];

    longint unsigned          cycle_count;

    logic signed [UNWRAP_W:0] expected_data;
    logic                     expected_last;
    longint unsigned          expected_in_cycle;
    //============================================================
    // DUT
    //============================================================
    sptial_diff #(
        .UNWRAP_W       (UNWRAP_W     ),
        .MAX_K          (K            )
    )   dut (
        .clk            (clk          ),       
        .rst_n          (rst_n        ),
        .active_k       (8'(K)         ),
        .s_axis_tvalid  (s_axis_tvalid),
        .s_axis_tdata   (s_axis_tdata ),
        .s_axis_tlast   (s_axis_tlast ),
        .s_axis_tready  (s_axis_tready),
        .m_axis_tvalid  (m_axis_tvalid),
        .m_axis_tdata   (m_axis_tdata ),
        .m_axis_tlast   (m_axis_tlast ),
        .m_axis_tready  (m_axis_tready),
        .sptial_empty   ()
    );

    //============================================================
    // READY CONTROL
    //============================================================


    typedef enum logic [1:0] {

        READY_ALWAYS = 2'd0,
        READY_STALL  = 2'd1,
        READY_RANDOM = 2'd2

    } ready_mode_t;


    ready_mode_t ready_mode;


    logic stall_ready;



    initial begin

        ready_mode = READY_ALWAYS;
        stall_ready = 1'b1;

    end



    always @(posedge clk) begin


        if(!rst_n) begin

            m_axis_tready <= 1'b0;

        end

        else begin


            case(ready_mode)


                READY_ALWAYS:
                begin
                    m_axis_tready <= 1'b1;
                end



                READY_STALL:
                begin
                    m_axis_tready <= stall_ready;
                end



                READY_RANDOM:
                begin
                    m_axis_tready <= $urandom_range(0,1);
                end



                default:
                begin
                    m_axis_tready <= 1'b1;
                end


            endcase

        end

    end

    //============================================================
    // Clock
    //============================================================

    initial clk = 1'b0;
    always  #5  clk = ~clk;


    //========================================================
    // Wait DUT drain all expected output
    //========================================================

    task automatic wait_expected_empty(
        input int timeout_cycles
    );
        int wait_count;
        begin
            wait_count = 0;
            while(exp_data_q.size() != 0) begin
                @(posedge clk);
                wait_count++;
                if(wait_count >= timeout_cycles) begin
                    $display(
                        "[%0t] FAILED: timeout waiting output drain",
                        $time
                    );
                    error_count++;
                    break;
                end
            end
            if(exp_data_q.size() == 0) begin
                $display(
                    "[%0t] PASS: expected queue drained",
                    $time
                );
            end
        end
    endtask
    //============================================================
    // check task
    //============================================================

    task automatic check(
        input   logic   condition,
        input   string  test_name
    );begin
        if(condition === 1'b1)
        begin
            $display("[%0t] PASS: %s",$time,test_name);
        end

        else
        begin
            $display("[%0t] FAIL:%s",$time,test_name);
            error_count++;
        end
    end

    endtask //check condition

    //============================================================
    // AXIS Driver
    //
    // 重点：
    //
    // 数据一旦摆上接口：
    //
    // valid = 1
    // data  = A
    //
    // 就一直保持，
    // 直到 valid && ready 真正握手。
    //============================================================
    task automatic send_axis(
        input logic signed [UNWRAP_W-1:0] data_i,
        input logic                       last_i
    );  begin
        @(negedge clk);

        s_axis_tvalid = 1'b1;
        s_axis_tdata  = data_i;
        s_axis_tlast  = last_i;

        // --------------------------------------------
        // 等待真正的 AXIS handshake
        // --------------------------------------------
        while (1) begin
            @(posedge clk);
            if(s_axis_tvalid&&s_axis_tready)    begin
                $display("[%0t] INPUT FIRE: data=%0d last=%0b",
                $time,
                $signed(s_axis_tdata),
                s_axis_tlast);
                
                break;
            end
        end

        // 握手已经完成
        // 下一半拍再撤掉 valid
        @(negedge clk);
        s_axis_tvalid = 1'b0;
        s_axis_tdata  = '0;
        s_axis_tlast  = 1'b0;
    end        
    endtask

    //============================================================
    // Reference model
    //
    // 注意：
    // 它本身没有 @(posedge clk)
    //
    // 因此它不负责“时序”。
    //
    // 谁调用它，谁决定它在哪个时刻更新。
    //
    // 我们只在 in_fire 时调用。
    //============================================================
    task automatic ref_update(
        input logic signed [UNWRAP_W-1:0] phase_i,
        input logic                       last_i
    );
      logic signed [UNWRAP_W:0] ref_diff;
      logic                     ref_valid;
      logic                     ref_last; 

      ref_valid = 0;
      ref_diff  = '0;
      ref_last  = 0;
    begin
      if(ref_hist_count<K) begin
          ref_hist_count = ref_hist_count+1'b1;
          ref_valid      = 1'b0;
      end else begin
          ref_diff       = $signed({phase_i[UNWRAP_W-1],phase_i})  - $signed({ref_hist[K-1][UNWRAP_W-1],ref_hist[K-1]});
          ref_valid      = 1'b1;
          ref_last       = last_i;
          expected_data = ref_diff;
          expected_last = last_i;
          expected_in_cycle = cycle_count;
          exp_data_q.push_back(expected_data);
          exp_last_q.push_back(expected_last);
          exp_cycle_q.push_back(expected_in_cycle);
      end
      for (int i = K-1; i > 0; i--)
        ref_hist[i] = ref_hist[i-1];

      ref_hist[0] = phase_i;
      if(last_i)  begin
        ref_hist_count = '0;
      end

      if (ref_valid) begin
        $display(
            "[%0t] REF PUSH : expected=%0d last=%0b queue_size=%0d",
            $time,
            ref_diff,
            last_i,
            exp_data_q.size()
      );
      end
      
    end
    endtask 
    //============================================================
    // Monitor + Scoreboard
    //============================================================
    always @(posedge clk) begin
      if(!rst_n)  begin
        cycle_count =0;
        ref_hist_count = '0;
        for (int i=0;i<K;i++) begin
          ref_hist[i] = '0;
        end

        exp_data_q.delete();
        exp_last_q.delete();
        exp_cycle_q.delete();
      end

      else begin
        cycle_count = cycle_count + 1;
        //====================================================
        // INPUT MONITOR
        //
        // DUT 真正接收一笔输入
        // → reference model 同步推进一次
        //====================================================
        if (s_axis_tvalid && s_axis_tready) begin

          ref_update(
            s_axis_tdata,
            s_axis_tlast
          );
          end
        //====================================================
        // OUTPUT MONITOR
        //
        // 下游真正消费一笔输出
        // → 从 expected queue 取最早的答案
        //====================================================
        if(m_axis_tvalid&&m_axis_tready) begin
          //DUT居然有输出，但参考队列为空
          if(exp_data_q.size() == 0)  begin
            $display("[%0t] FAILED: DUT produced unexpected output",
            $time);
            error_count++;
          end
        

        else begin
          expected_data     = exp_data_q.pop_front();
          expected_last     = exp_last_q.pop_front();
          expected_in_cycle = exp_cycle_q.pop_front();
          //================================================
          // Compare data
          //================================================
          if (m_axis_tdata !== expected_data) begin

            $display(
              "[%0t] FAILED DATA: DUT=%0d EXPECTED=%0d",
              $time,
              $signed(m_axis_tdata),
              $signed(expected_data)
              );

            error_count++;
          end
          else begin
            $display("[%0t] PASSED DATA: %0d",$time,$signed(m_axis_tdata));
          end
          //================================================
          // Compare last
          //================================================
          if (m_axis_tlast !== expected_last) begin
            $display(
                "[%0t] FAILED LAST: DUT=%0b EXPECTED=%0b",
                $time,
                m_axis_tlast,
                expected_last
            );
            error_count++;
          end
          //================================================
          // 显示这笔 transaction 经历了多少拍
          //
          // m_ready始终为1时，
          // 你可以观察这里是不是 2
          //
          // 有 stall 时可能 > 2
          //================================================
          $display(
              "[%0t] OUTPUT FIRE: latency=%0d cycles, queue_size=%0d",
              $time,
              cycle_count - expected_in_cycle,
              exp_data_q.size()
          );
          end
        end
      end
    end

   //============================================================
    // Main Test
    //============================================================

    initial begin
        
        error_count     = 0;
        s_axis_tvalid   = 1'b0;
        s_axis_tdata    = '0;
        s_axis_tlast    = 1'b0;

        m_axis_tready   = 1'b0;
        rst_n           = 1'b0;

        //========================================================
        // RESET
        //========================================================
        repeat (3)
            @(posedge clk);

        @(negedge clk);

        rst_n = 1'b1;
        //========================================================
        // TEST 1
        // Normal transfer
        //
        // downstream始终ready
        // 可以观察 latency
        //========================================================

        $display("\n========== TEST 1 : NORMAL ==========\n");

        ready_mode = READY_ALWAYS;


        send_axis(32'sd8192,   1'b0);   // +45 deg
        send_axis(32'sd16384,  1'b0);   // +90 deg
        send_axis(32'sd24576,  1'b0);   // +135 deg
        send_axis(32'sd40960,  1'b0);   // +225 deg 
        send_axis(32'sd57344,  1'b0);   // +315 deg
        send_axis(32'sd73728,  1'b1);   // +405 deg 


        // 等待所有输出出来
        // 等待所有 expected 被 DUT 消费
        wait_expected_empty(100);


        //========================================================
        // TEST 2
        // Output stall
        //
        // 先让 downstream 不接收
        //========================================================

        $display("\n========== TEST 2 : STALL ==========\n");
        
        
        ready_mode = READY_STALL;
        
        
        // 一开始阻塞
        stall_ready = 1'b0;
        
        // 等ready真正变成0
        @(posedge clk);
        #1;
        
        check(
            m_axis_tready==0,
            "READY LOW"
        );
        $display(
                "[%0t] ready=%b stall_ready=%b valid=%b",
                $time,
                m_axis_tready,
                stall_ready,
                m_axis_tvalid
            );
        // 输入一帧
        send_axis(32'sd8192,0);
        send_axis(32'sd16384,0);
        send_axis(32'sd24576,0);
        send_axis(32'sd40960,1);
        
        
        // 等待真正进入stall
        wait(
            m_axis_tvalid &&
            !m_axis_tready
        );
        
        
        #1;
        
        
        check(
            s_axis_tready===1'b0,
            "STALL: input ready deasserted"
        );
        
        
        expected_data = m_axis_tdata;
        expected_last = m_axis_tlast;
        
        
        
        repeat(3) begin
        
            @(posedge clk);
        
            #1;
        
            check(
                m_axis_tvalid===1'b1,
                "STALL: valid hold"
            );
        
            check(
                m_axis_tdata===expected_data,
                "STALL: data hold"
            );
        
            check(
                m_axis_tlast===expected_last,
                "STALL: last hold"
            );
            $display(
                "[%0t] ready=%b stall_ready=%b valid=%b",
                $time,
                m_axis_tready,
                stall_ready,
                m_axis_tvalid
            );
        
        end
        
        
        //释放
        stall_ready = 1'b1;
        
        
        wait_expected_empty(100);
        //============================================================
        // TEST3
        // Random
        //============================================================
        $display("TEST3 RANDOM");


        ready_mode = READY_RANDOM;
        
        
        
        for(int i=0;i<100;i++)
        
        begin
        
        
            send_axis(
            
                i*10,
        
                (i==99)
        
            );
        
        
        end
        
        
        
        wait_expected_empty(500);

        //========================================================
        // END
        //========================================================

        $display("\n====================================");

        if (error_count == 0)

            $display("ALL TESTS PASSED");

        else

            $display(
                "TEST FAILED: error_count = %0d",
                error_count
            );

        $display("====================================\n");


        $finish;

    end

endmodule
