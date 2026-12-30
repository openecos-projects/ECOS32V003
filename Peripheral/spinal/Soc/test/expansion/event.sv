`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  localparam BASE='h4000d000;
  bit [39:0] rise,fall;
  bit [3:0] trgo,mode;
  bit [15:0] exti;
  wire [6:0] events;
  AxiLite4Event dut(`AXI,.rise(rise),.fall(fall),.trgo(trgo),.pulseMode(mode),.exti(exti),.events(events));
  initial begin
    reset(); mode=15;
    for(integer sink=0;sink<7;sink++) begin
      for(integer id=1;id<=101;id++) begin
        put(BASE+4*sink,id);get(BASE+4*sink,id);
        if(id==35) put(BASE+36,1<<sink);
        else begin
          if(id<=16) rise[id-1]=1;
          else if(id<=32) fall[id-17]=1;
          else if(id<=34) trgo[id-33]=1;
          else if(id<=59) rise[id-20]=1;
          else if(id<=83) fall[id-44]=1;
          else if(id<=85) trgo[id-82]=1;
          else exti[id-86]=1;
          tick();eq(events,1<<sink,"route");rise=0;fall=0;trgo=0;exti=0;tick();eq(events,0,"pulse");
        end
        get(BASE+32,1<<sink);put(BASE+32,127);
      end
      put(BASE+4*sink,0);
    end
    $display("PASS event 101x7 %0d MHz checks=%0d",`MHZ,checks);$finish;
  end
endmodule
