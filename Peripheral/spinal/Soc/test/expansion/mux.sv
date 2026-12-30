`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  bit [39:0] pins;
  bit [98:0] sources,en;
  wire [39:0] data,oe;
  wire [98:0] feedback;
  AxiLite4Mux dut(`AXI,.pad_i(pins),.pad_o(data),.pad_oen(oe),
    `include "routes.svh"
  );
  integer p,f,code;
  initial begin
    pins='1;en='1;sources='1;reset();
    for(p=0;p<40;p++) begin
      f=p<16?p:p+29;get(p*4,f);get(256+4*f,p<16?p:p+1);
    end
    get(368,16);put(368,16);pins=0;#1;eq(feedback[28],1,"legacy disconnect");
    for(p=0;p<40;p++) begin
      code=p<16?p:p+1;pins=40'b1<<p;
      for(f=0;f<99;f++) begin
        sources=99'b1<<f;put(p*4,f);eq({oe[p],data[p]},f==32?0:3,"output");
        put(256+4*f,code);eq(feedback[f],1,"input");pins[p]=0;#1;eq(feedback[f],0,"live");pins[p]=1;
      end
    end
    put(156,255);get(156,32);put(644,255);get(644,16);get('h528,0);
    put('h504,128);put(156,16);get(156,32);put('h514,2);put(644,1);get(644,16);
    put(368,41);get(368,16);get('h528,1);
    $display("PASS MUX40x99 %0d MHz checks=%0d",`MHZ,checks);$finish;
  end
endmodule
