`timescale 1ps/1ps
// Digital phase sweep. Keep the strap constant and sample away from the
// active simulation region. This cannot model analog skew or metastability.
module clock_phase_case #(parameter integer PHASE=0) (output bit done);
  bit clkin, pll_clk, run=1, por_n=1;
  wire pll_en, sys_clk, ready, fault;
  ClockSystem dut(.pll_mode(1'b1), .*);
  always #20000 clkin=!clkin;
  initial begin
    // Include exact coincidence and 1 ps either side of the reference edge.
    #(PHASE==0 ? 5000 : PHASE==1 ? 5001 : PHASE==2 ? 4999 : PHASE*311);
    forever #5000 if(run) pll_clk=!pll_clk;
  end
  time last_edge, enabled;
  integer ready_count=0, wraps=0;
  always @(posedge sys_clk) last_edge=$time;
  always @(posedge pll_en) enabled=$time;
  always @(posedge ready) begin
    if(!por_n || !pll_en || fault || $time!=last_edge || $time-enabled<21280000)
      $fatal(1,"phase=%0d premature/asynchronous release",PHASE);
    ready_count++;
  end
  reg [9:0] previous;
  always @(negedge pll_clk) begin
    if(ready && !$onehot(dut.gray ^ previous)) $fatal(1,"phase=%0d Gray counter",PHASE);
    if(ready && dut.binary==0) wraps++;
    previous=dut.gray;
  end
  initial begin
    #10 por_n=0;
    for(integer trial=0;trial<2;trial++) begin
      repeat(3) @(negedge clkin);
      // Release POR at different phases of both the reference and PLL clocks.
      #(1+((PHASE*1237+trial*19999)%40000)); por_n=1;
      repeat(570) @(negedge clkin);
      if({ready,fault,pll_en}!==3'b101 || ready_count!=trial+1)
        $fatal(1,"phase=%0d qualification or restart failed",PHASE);
      repeat(310) begin
        @(negedge clkin); #2;
        if({ready,fault,pll_en}!==3'b101) $fatal(1,"phase=%0d unexpected fault",PHASE);
      end
      if(trial==0) @(negedge pll_clk); else @(posedge pll_clk);
      #3 run=0;
      repeat(6) @(negedge clkin);
      if({ready,fault,pll_en}!==3'b010) $fatal(1,"phase=%0d no isolation on stop",PHASE);
      run=1; repeat(40) @(negedge clkin);
      if({ready,fault,pll_en}!==3'b010) $fatal(1,"phase=%0d fault cleared without POR",PHASE);
      #17 por_n=0; #2;
      if({ready,fault,pll_en}!==0) $fatal(1,"phase=%0d POR did not isolate",PHASE);
    end
    if(wraps<2) $fatal(1,"phase=%0d no Gray wrap",PHASE);
    done=1;
  end
endmodule

module clock_phase_tb;
  wire [31:0] done;
  for(genvar i=0;i<32;i++) begin : phases
    clock_phase_case #(.PHASE(i)) sample(done[i]);
  end
  initial begin
    wait(&done);
    $display("PASS 32 PLL phases, 64 reset releases, Gray wrap, stopped high/low and sticky fault");
    $finish;
  end
  initial #100000000 $fatal(1,"phase sweep timeout %h",done);
endmodule
