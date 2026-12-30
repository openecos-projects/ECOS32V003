`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  bit [`PINS-1:0] pins;
  wire [`PINS-1:0] oe,data;
  wire rx;
  AxiLite4Mux dut(`AXI,.pad_i(pins),.pad_o(data),.pad_oen(oe),
    .function_16_o(1'b1),.function_16_oen(1'b1),.function_28_i(rx),
    .function_32_o(1'b1),.function_32_oen(1'b1));
  initial begin
    reset();get(368,16);eq(rx,1,"idle");put(0,16);eq({oe[0],data[0]},3,"TX");
    put(0,32);eq({oe[0],data[0]},0,"reserved slot");
    for(integer p=0;p<`PINS;p++) begin
      put(368,p<16?p:p+1);eq(rx,0,"connected low");pins[p]=1;#1;eq(rx,1,"connected high");pins[p]=0;
      put(368,16);get(368,16);eq(rx,1,"legacy idle");
      put(368,255);get(368,16);eq(rx,1,"alternate idle");
    end
    get('h528,0);$display("PASS MUX pins=%0d legacy disconnect and UART routes",`PINS);$finish;
  end
endmodule
