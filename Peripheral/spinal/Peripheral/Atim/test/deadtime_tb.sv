`timescale 1ns/1ps
module deadtime_tb;
  bit clk, resetn, direction, allow;
  logic [15:0] ticks;
  wire mainOn, compOn;
  DeadTime dut(direction,allow,ticks,mainOn,compOn,clk,resetn);
  integer cycle, due, checks;
  bit previous, enabled;
  task automatic step(input bit d, en, input integer n);
    begin
      allow=en; direction=d; ticks=n;
      if (!enabled || d!=previous) due=cycle+n;
      previous=d; enabled=en;
      #5 clk=1; #1;
      if ({mainOn,compOn} !== ((en && cycle>=due) ? (d ? 2'b10 : 2'b01) : 2'b00))
        $fatal(1,"DT cycle=%0d due=%0d dir=%b N=%d",cycle,due,d,n);
      checks++; cycle++; #4 clk=0;
    end
  endtask
  integer n,i,j,k;
  initial begin
    cycle=0; checks=0; step(0,0,0); resetn=1;
    for(i=0;i<9;i++) begin
      case(i) 0:n=0;1:n=1;2:n=2;3:n=40;4:n=255;5:n=256;6:n=32767;7:n=32768;8:n=65535; endcase
      for(j=0;j<2;j++) begin
        step(j,0,0); step(j,1,n); repeat(n+1) step(j,1,7);
        if(n>=2) for(k=-1;k<=1;k++) begin
          repeat(n+k) step(!j,1,n);
          repeat(n+1) step(j,1,n);
        end
      end
    end
    repeat(10000) step($urandom,$urandom_range(7)!=0,$urandom_range(5));
    $display("PASS DT-01/02 %0d cycles",checks); $finish;
  end
endmodule
