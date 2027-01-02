`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  bit [15:0] pins;
  wire [15:0] data,oe;
  bit [44:0] sources,en;
  wire [44:0] feedback;
  AxiLite4Mux dut(`AXI,.pad_i(pins),.pad_o(data),.pad_oen(oe),
    `include "routes.svh"
  );
  initial begin
    pins=16'h5555; sources=45'h1abcd56789ab; en='1; en[32]=0; sources[32]=0;
    reset(); eq(data,sources[15:0],"reset routes");eq(feedback[15:0],pins,"reset input");
    eq({feedback[23],feedback[28],feedback[30]},7,"inactive high");
    fork
      put(0,1);
      begin
        wait(aw && w && awr && wr); tick();eq(oe[0],0,"break");
        tick();eq(oe[0],0,"change while released");tick();eq({oe[0],data[0]},{1'b1,sources[1]},"make");
      end
    join
    for(integer p=0;p<16;p++) for(integer f=0;f<45;f++) begin
      put(4*p,f);eq({oe[p],data[p]},{en[f],sources[f]},"output route");
      put(256+4*f,p);eq(feedback[f],pins[p],"input route");
      pins[p]=!pins[p]; #1;eq(feedback[f],pins[p],"live feedback");
      // Slot 32 is tied off in Soc.scala, even if nearby sources change.
      if(f!=32) sources[f]=!sources[f]; #1;eq(data[p],sources[f],"live output");
    end
    put(0,16);put(4,16);sources[16]=1;#1;eq({oe[1:0],data[1:0]},15,"one to many");
    put(0,255);get(0,32);eq({oe[0],data[0]},0,"released");get('h528,0);
    put(0,2,2);get(0,32);put(368,255);get(368,16);get('h528,0);
    put(0,200);get(0,32); get('h528,1);put('h528,1);get('h528,0);
    put(368,42);get(368,16);eq(feedback[28],1,"idle");get('h528,1);
    put(0,7);put('h500,1);put(0,4);get(0,7);
    put(420,2);put('h50c,512);put(420,4);get(420,2);
    reset();get('h500,0);get('h50c,0);get('h528,0);
    $display("PASS MUX checks=%0d",checks);$finish;
  end
endmodule
