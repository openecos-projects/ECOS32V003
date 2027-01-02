`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  localparam BASE='h40009000;
  bit [31:0] access,hold,blockReset;
  bit dma;
  wire [31:0] clocks,rst,run;
  wire ok;
  AxiLite4Rcc dut(`AXI,.externalReset(1'b0),.watchdogReset(1'b0),.access_1(access),
    .keepRunning(hold),.resetBlock(blockReset),.dmaActive(dma),.cpuIdle(1'b0),.wake(1'b0),
    .pllLock(1'b0),.systemResetn(ok),.clocks(clocks),.resetnOut(rst),.running(run));
  bit [31:0] trips;
  always @(negedge clk) if(ok) trips |= ~rst;
  initial begin
    reset();get(BASE+92,-1);get(BASE,255);get(BASE+64,-1);put(BASE,0);get(BASE+64,'hffffff00);
    put(BASE+64,0,10);get(BASE+64,'h00ff0000);put(BASE+64,0);
    for(integer i=0;i<32;i++) begin
      put(BASE+68,1<<i);eq(run,1<<i,"enable");tick();eq(clocks,1<<i,"physical gate");
      put(BASE+72,1<<i);tick();eq(clocks,0,"gate off");access=1<<i;repeat(2) tick();eq(clocks,access,"wake");
      trips=0;put(BASE+76,-1);get(BASE+80,i==2?-1:1<<i);eq(trips,i==2?0:~access,"protected reset");
      put(BASE+80,-1);access=0;tick();trips=0;put(BASE+76,1<<i);eq(trips,1<<i,"pulse");
    end
    hold='h80000100;blockReset=hold;repeat(2) tick();eq(clocks,hold,"high busy override");
    put(BASE+76,hold);get(BASE+80,hold);put(BASE+80,-1,2);get(BASE+80,'h80000000);
    put(BASE+16,255);get(BASE+80,'h80000000);put(BASE+80,-1,8);get(BASE+80,0);
    blockReset=0;hold=0;tick();eq(clocks,0,"busy release");
    dma=1;repeat(2) tick();eq(clocks,-1,"DMA awake");put(BASE+76,-1);get(BASE+80,-1);
    $display("PASS RCC32 %0d MHz checks=%0d",`MHZ,checks);$finish;
  end
endmodule
