`timescale 1ns/1ps
module tb;
  `include "axi.svh"
`ifdef TIMER
  wire irq;
  localparam BASE=32'h40007000;
  `TOP dut(`AXI,.irq(irq));
`else
  localparam BASE=32'h40017000;
  `TOP dut(`AXI);
`endif
  task automatic badread(input integer addr);
    ra=addr;ar=1;eq(arr,1,"AR ready");tick();ar=0;
    repeat(3) begin eq({rv,rresp},6,"read SLVERR");eq(rd,0,"error data");tick();end
    rr=1;tick();rr=0;
  endtask
  task automatic launch(input integer addr,data,input [3:0] lanes);
    wa=addr;wd=data;mask=lanes;aw=1;w=1;
    eq({awr,wr},3,"AW/W ready");tick();aw=0;w=0;
  endtask
  task automatic badwrite(input integer addr,data,input [3:0] lanes=15);
    launch(addr,data,lanes);tick();
    repeat(3) begin eq({bv,bresp},6,"write SLVERR");tick();end
    br=1;tick();br=0;
  endtask
  initial begin
    reset();
    badread(BASE+1);badread(BASE+'h1000);badread(BASE+'hffc);
    badwrite(BASE+2,1);badwrite(BASE+'h1000,1);
    // Reset discards an unpaired address and a stalled read response.
    wa=BASE;aw=1;ar=1;ra=BASE;tick();eq(rv,1,"read accepted");
    reset();eq({rv,bv,awr,wr},3,"reset channels");
`ifdef TIMER
    get(BASE,0);get(BASE+4,0);get(BASE+8,0);get(BASE+12,0);get(BASE+16,`MHZ*1000000);
    badread(BASE+20);badwrite(BASE,9);badwrite(BASE+8,1);badwrite(BASE+16,0);
    badwrite(BASE+12,3);badwrite(BASE+4,1,3);put(BASE+4,123,0);get(BASE+4,0);
    put(BASE+4,-1);get(BASE+4,-1);
    put(BASE,1);get(BASE+8,32'hfffffffc);put(BASE,0);
    read(BASE+8,value);repeat(6) tick();get(BASE+8,value);
    // A one-shot records expiry even with IRQ masked.
    put(BASE+4,0);put(BASE,1);get(BASE,0);get(BASE+12,1);eq(irq,0,"masked expiry");
    put(BASE+12,1);put(BASE+4,-1);
    // At commit AR sees the previous reload. Stall both responses.
    launch(BASE+4,7,15);ar=1;ra=BASE+4;tick();ar=0;
    repeat(4) begin eq({bv,bresp,rv,rresp},36,"simultaneous");eq(rd,-1,"old load");tick();end
    br=1;rr=1;tick();br=0;rr=0;get(BASE+4,7);
    launch(BASE,3,15);tick();eq({bv,bresp},4,"start");
    br=1;ra=BASE+8;ar=1;tick();ar=0;br=0;
    repeat(7) begin eq(irq,0,"early IRQ");eq(rd,7,"stalled count");tick();end
    eq(irq,1,"8th tick");eq(rd,7,"snapshot after expiry");rr=1;tick();rr=0;
    get(BASE,2);get(BASE+8,0);get(BASE+12,1);
    put(BASE,0);eq(irq,0,"masked");get(BASE+12,1);
    put(BASE,2);eq(irq,1,"unmask");put(BASE+12,0);eq(irq,1,"W0");
    put(BASE+12,1);eq(irq,0,"W1C");
    put(BASE+4,3);launch(BASE,7,15);tick();br=1;
    repeat(3) begin tick();eq(irq,0,"period");end
    tick();eq(irq,1,"first wrap");br=0;
    launch(BASE+12,1,15);tick();eq(irq,0,"clear mid-period");br=1;tick();br=0;
    eq(irq,0,"before wrap");tick();eq(irq,1,"second wrap");
    put(BASE,0);put(BASE+12,1);put(BASE+4,0);put(BASE,7);
    put(BASE+12,1);eq(irq,1,"timeout beats clear");
    reset();eq(irq,0,"reset IRQ");get(BASE,0);get(BASE+12,0);
`else
    badread(BASE+60);get(BASE+52,7);badwrite(BASE+52,0);badwrite(BASE,0);badwrite(BASE+40,-1);
    get(BASE,'h534f4345);get(BASE+4,'h30563233);get(BASE+8,'h3330);
    get(BASE+16,`MHZ*1000000);get(BASE+20,'h40001101);get(BASE+24,'h40014);
    get(BASE+28,'h03010328);get(BASE+32,'h10080202);
`ifdef PERSONAL
    get(BASE+56,40000);get(BASE+12,'h89abcdef);get(BASE+36,7);get(BASE+40,'h01234567);
    get(BASE+44,'h76543210);get(BASE+48,'hfedcba98);
`else
    get(BASE+56,32768);get(BASE+12,'ha0000);get(BASE+36,1);get(BASE+40,0);get(BASE+44,0);get(BASE+48,0);
`endif
`endif
    $display("PASS %m %d MHz checks=%0d",`MHZ,checks);$finish;
  end
endmodule
