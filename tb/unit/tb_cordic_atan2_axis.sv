`timescale 1ns/1ps

module tb_cordic_atan2_axis ();

parameter int IN_W       = 34;
parameter int PHASE_W    = 16;
parameter int LATENCY    = 16;
parameter int FIFO_DEPTH = 4;
parameter int CNT_W      = 3;


logic clk;
logic rst_n;


// AXIS input
logic                       s_valid;
logic                       s_ready;
logic signed [IN_W-1:0]     s_real;
logic signed [IN_W-1:0]     s_imag;
logic                       s_last;


// AXIS output
logic                       m_valid;
logic                       m_ready;
logic signed [PHASE_W-1:0]  m_phase;
logic                       m_last;
logic        [CNT_W-1:0]    dbg_fifo_count;
logic        [CNT_W-1:0]    dbg_reserved_count;

int error_count;



//============================================================
// DUT
//============================================================

cordic_atan2_axis #(
    .IN_W       (IN_W),
    .PHASE_W    (PHASE_W),
    .LATENCY    (LATENCY),
    .FIFO_DEPTH (FIFO_DEPTH),
    .CNT_W      (CNT_W)
)
dut(
    .clk(clk),
    .rst_n(rst_n),

    .s_valid(s_valid),
    .s_ready(s_ready),
    .s_real(s_real),
    .s_imag(s_imag),
    .s_last(s_last),

    .m_valid(m_valid),
    .m_ready(m_ready),
    .m_phase(m_phase),
    .m_last(m_last),
    .dbg_reserved_count(dbg_reserved_count),
    .dbg_fifo_count(dbg_fifo_count)
);



//============================================================
// clock
//============================================================

initial begin
    clk = 0;
    forever #5 clk = ~clk;
end



//============================================================
// check task
//============================================================

task automatic check(
    input logic condition,
    input string name
);

begin

    if(condition === 1'b1)
    begin
        $display("[%0t] PASS: %s",$time,name);
    end

    else
    begin
        $display("[%0t] FAIL: %s",$time,name);
        error_count++;
    end

end

endtask



//============================================================
// AXIS input stall monitor
// valid=1 ready=0
// hold data until handshake
//============================================================

logic prev_stall;

always_ff @(posedge clk)
begin

    prev_stall <= s_valid && !s_ready;

    if(prev_stall)
    begin
        assert(
            $stable({s_valid,s_real,s_imag,s_last})
        );
    end

end


//============================================================
// main
//============================================================

initial begin


error_count = 0;


rst_n   = 0;

s_valid = 0;
s_real  = 0;
s_imag  = 0;
s_last  = 0;

m_ready = 0;



//============================================================
// RESET
//============================================================

repeat(3)
    @(posedge clk);


@(negedge clk);

rst_n = 1;


@(posedge clk);

#1;

check(
    (s_ready==1'b1)&&
    (m_valid==1'b0),
    "reset"
);




//============================================================
// TEST1
// Fill credit
//
// A B C D
// FIFO_DEPTH=4
//============================================================


// A
@(negedge clk);

s_valid=1;
s_real =1;
s_imag =0;
s_last =0;


// B
@(negedge clk);

s_real =1;
s_imag =1;


// C
@(negedge clk);

s_real =1;
s_imag =-1;


// D
@(negedge clk);

s_real=-1;
s_imag=1;
s_last=1;



// wait until 4 transactions accepted

repeat(4)
begin
    @(posedge clk);
end



//============================================================
// TEST1 CHECK
// credit full
//============================================================

@(negedge clk);


check(
    s_ready==0,
    "credit full block input"
);


wait(dut.fifo_count == FIFO_DEPTH);

$display("FIFO FULL");
//============================================================
// send E
// but should be blocked
//============================================================


s_valid=1;
s_real =2;
s_imag =2;
s_last=1;



repeat(3)
begin

    @(negedge clk);

    check(
        s_ready==0,
        "stall fifth input"
    );

end



//============================================================
// TEST2
// release backpressure
//
// A pop
// E push into CORDIC
//============================================================



@(negedge clk);

m_ready=1;



@(posedge clk);


// this cycle:
// fifo_pop=1
// in_fire=1

#1;


check(
    s_ready==1,
    "pop and push same cycle"
);
$display(
"t=%0t s_ready=%b m_valid=%b m_ready=%b in_fire=%b out_fire=%b fifo_count=%d",
$time,
s_ready,
m_valid,
m_ready,
s_valid&&s_ready,
m_valid&&m_ready,
dbg_fifo_count
);


// handshake finished
// remove E

@(negedge clk);

s_valid=0;
s_real=0;
s_imag=0;
s_last=0;



//============================================================
// B output
//============================================================

check(
    (m_valid==1)&&
    (m_phase==$signed(PHASE_W'(8192))),
    "output B waiting"
);

@(posedge clk);

#1;


$display(
"t=%0t s_ready=%b m_valid=%b m_ready=%b in_fire=%b out_fire=%b phase=%d,fifo_count = %d",
$time,
s_ready,
m_valid,
m_ready,
s_valid&&s_ready,
m_valid&&m_ready,
m_phase,
dbg_fifo_count
);

// C
check(
    (m_valid==1)&&
    (m_phase==$signed(PHASE_W'(-8192))),
    "output C waiting"
);
@(posedge clk);

#1;





// D

@(posedge clk);
check(
    (m_valid==1)&&
    (m_phase==$signed(PHASE_W'(24576))),
    "output D waiting"
);
#1;






//============================================================
// FIFO empty
// E still in CORDIC
//============================================================

@(posedge clk);

#1;


check(
    m_valid==0,
    "fifo empty while pipeline running"
);



//============================================================
// wait E return
//============================================================

repeat(12)
    @(posedge clk);


#1;


check(
    (m_valid==1)&&
    (m_phase==$signed(PHASE_W'(8192)))&&
    (m_last==1),
    "E return"
);




//============================================================
// finish
//============================================================


if(error_count==0)
    $display("========== ALL PASS ==========");
else
    $display("========== FAIL %0d ==========",error_count);


$finish;


end


endmodule