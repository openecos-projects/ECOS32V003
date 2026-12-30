`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  bit [15:0] pins;
  wire [15:0] data,oe,rise,fall;
  wire irq;
  AxiLite4Gpio dut(`AXI,.dio_i(pins),.dio_o(data),.dio_oen(oe),.rise(rise),.fall(fall),.irq(irq));
  initial begin
    pins=16'h8000; reset(); get(20,0);get(24,0);eq(oe,0,"reset");
    put(8,65535); put(0,16'h55aa); put(36,16'hffff,1);get(0,16'h5555);
    put(12,16'haa00);put(16,16'h0055);get(0,16'hff00);
    put(40,16'hff01);eq(oe,255,"OD release");eq(data,0,"OD low");
    put(60,16'hff00);put(8,0);get(8,16'hff00);put(40,0);get(40,16'hff00);
    put(60,0);get(60,16'hff00);put(36,16'hff00);eq(oe,16'hff00,"OD sink");
    reset(); pins=0;repeat(5) tick();put(24,65535);
    put(44,1);put(48,2);put(28,1);pins=1;repeat(3) tick();pins=0;repeat(15) tick();get(4,0);get(20,0);
    pins=1;repeat(15) tick();get(4,1);get(20,1);eq(irq,1,"rise irq");put(20,1);eq(irq,0,"W1C");
    put(52,1);eq(irq,1,"high level");put(52,0);put(56,1);pins=0;repeat(15) tick();eq(irq,1,"low level");get(24,1);
    put(56,0);put(32,1);eq(irq,1,"fall irq");put(24,1);eq(irq,0,"clear");
    for(integer i=0;i<16;i++) begin
      put(0,1<<i);get(0,1<<i);put(36,1<<i);get(0,0);
    end
    // Commit W1C on the same edge as a newly synchronized input transition.
    reset();pins=2;repeat(2) tick();eq(rise,2,"synchronized rising pulse");
    order=2;put(20,2);get(20,2);eq(rise,0,"one cycle pulse");
    pins=0;repeat(2) tick();eq(fall,2,"synchronized falling pulse");
    order=2;put(24,2);get(24,2);eq(fall,0,"one cycle pulse");
    put(48,123);put(44,2);put(60,2);put(48,456);put(44,0);get(48,123);get(44,2);
    put(36,65535,0);get(0,0);
    $display("PASS GPIO checks=%0d",checks);$finish;
  end
endmodule
