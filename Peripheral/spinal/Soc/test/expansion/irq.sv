`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  localparam BASE='h40010000;
  bit [31:0] src;
  wire [3:0] irq;
  IrqGroups dut(`AXI,.sources(src),.irq(irq));
  initial begin
    reset();get(BASE,0);get(BASE+4,0);src=-1;tick();src=0;get(BASE+4,0);
    for(integer i=0;i<32;i++) begin
      put(BASE,1<<i);src=1<<i;tick();eq(irq,1<<(i/8),"group");
      put(BASE+4,1<<i);get(BASE+4,1<<i);src=0;put(BASE,0);eq(irq,0,"masked");
      get(BASE+4,1<<i);get(BASE+16,0);put(BASE+4,1<<i);get(BASE+4,0);
    end
    put(BASE,-1);put(BASE+8,-1);eq(irq,15,"SW all");put(BASE+4,-1,5);get(BASE+4,'hff00ff00);
    put(BASE,0,2);get(BASE+16,'hff000000);reset();eq(irq,0,"reset");
    $display("PASS IRQ groups %0d MHz checks=%0d",`MHZ,checks);$finish;
  end
endmodule
