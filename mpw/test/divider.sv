`timescale 1ns/1ps
// Darch holds valid and operands through ready, then asserts reset on finish.
module divider_tb;
  bit clock, reset, valid;
  bit [31:0] arg1, arg2, seed;
  bit [1:0] opt;
  wire [31:0] res;
  wire ready;
  integer checks=0;
  darch_div dut(.*);
  always #5 clock=!clock;

  task automatic clear;
    reset=1; valid=0;
    @(negedge clock); reset=0;
    // Exercise the idle remainder path before any divisor has been accepted.
    opt=2; #1;
    if({ready,res}!==33'b0) $fatal(1,"unknown divider state after reset: %b %h",ready,res);
  endtask

  task automatic check(input [31:0] a,b, input [1:0] op);
    reg [31:0] expected;
    integer count;
    begin
      if(!b) expected=op[1] ? a : 32'hffffffff;
      else case(op)
        0: expected=$signed(a)/$signed(b);
        1: expected=a/b;
        2: expected=$signed(a)%$signed(b);
        3: expected=a%b;
      endcase
      arg1=a; arg2=b; opt=op; valid=1;
      count=0;
      do begin
        @(negedge clock); count++;
        if(count>18) $fatal(1,"divider timeout");
      end while(ready!==1);
      if(res!==expected) $fatal(1,"div op=%b a=%h b=%h got=%h expected=%h",op,a,b,res,expected);
      checks++;
      clear();
    end
  endtask

  initial begin
    seed=32'hec053200;
    clear();
    for(integer op=0;op<4;op++) begin
      check('h80000000,'hffffffff,op);
      check('h80000000,1,op);
      check('hffffffff,0,op);
      check(0,0,op);
      check(17,'h80000000,op);
      check('h80000001,3,op);
      for(integer i=0;i<1024;i++) begin
        seed^=seed<<13; seed^=seed>>17; seed^=seed<<5;
        check(seed, (seed ^ 32'hbf58476d) >> (i%32), op);
      end
    end
    // Flush in-flight divisions at every iterative step and immediately reuse.
    for(integer i=1;i<=16;i++) begin
      arg1=32'h7fffffff; arg2=7; opt=0; valid=1;
      repeat(i) @(negedge clock);
      clear();
      check(32'h87654321,13,i%4);
    end
    $display("PASS divider reset, signed/unsigned DIV/REM and flush checks=%0d",checks);
    $finish;
  end
endmodule
