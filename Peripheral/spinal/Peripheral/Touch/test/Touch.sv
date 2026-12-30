`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  localparam B=32'h40031000;
  wire irq,busy,start;
  wire [3:0] channel;
  wire [7:0] tag;
  bit [7:0] responseTag;
  bit late;
  logic valid=0;
  logic [15:0] sample=0;
  AxiLite4Touch dut(`AXI,.irq(irq),.busy(busy),.start(start),.channel(channel),.tag(tag),.responseTag(responseTag),.valid(valid),.sample(sample));

  integer requests=0, latency=2, delayLeft=0, cycle=0, lastStart=0, spacing=0;
  integer level=1000, held=0;
  logic [9:0] drop=0;
  logic [39:0] history=0;
  bit prevStart=0;
  always @(posedge clk) begin
    cycle=cycle+1;
    valid<=0;
    if (!resetn) begin
      delayLeft=0; prevStart=0;
    end else begin
      if (start) begin
        if (!busy || prevStart || channel>9 || delayLeft) $fatal(1,"invalid request");
        requests=requests+1;
        history={history[35:0],channel};
        spacing=cycle-lastStart; lastStart=cycle;
        held=channel;
        if(late && channel==9) begin responseTag<=tag-1;sample<=16'hdead;valid<=1;end
        if (!drop[channel]) delayLeft=latency;
      end
      if (busy && channel!==held[3:0]) $fatal(1,"channel changed without start");
      if (delayLeft>0) begin
        delayLeft=delayLeft-1;
        if (!delayLeft) begin valid<=1;responseTag<=tag;sample<=level+held;end
      end
      prevStart=start;
    end
  end
  task automatic scan(input integer cmd=1);
    put(B+44,1);
    put(B,cmd);
    while(busy) tick();
    get(B+44,1);
  endtask
  task automatic bad(input integer address);
    wa=address;wd=-1;mask=15;aw=1;w=1;ar=1;ra=address;
    tick();aw=0;w=0;ar=0;tick();
    eq({bv,bresp,rv,rresp},6'b110110,"SLVERR");eq(rd,0,"bad read");
    br=1;rr=1;tick();br=0;rr=0;
  endtask
  integer i,n;
  initial begin
    reset();
    get(B,0);get(B+4,0);get(B+8,100000);get(B+12,1024);get(B+16,'h80010);get(B+20,1);
    bad(B+1);bad(B+'h1000);bad(B+'h68);
    put(B,1);get(B+44,0);eq(requests,0,"empty mask");
    put(B+4,'hff,1);put(B+4,'hff00,2);get(B+4,'h3ff);
    scan();get(B+24,0);get(B+28,0);get(B+32,0);
    scan(2);eq(history,40'h0123456789,"scan order");get(B+24,'h3ff0000);
    for(i=0;i<10;i=i+1) begin
      get(B+64+4*i,1000+i);get(B+128+4*i,1000+i);
    end
    put(B+4,'h201);put(B+20,2);
    level=1016;scan();get(B+28,0);
    level=1015;scan();level=1016;scan();get(B+28,0);
    scan();get(B+28,'h201);get(B+32,'h201);eq(irq,0,"masked press");
    put(B+48,1);eq(irq,1,"press irq");put(B+32,-1,1);get(B+32,'h200);
    put(B+32,-1,2);eq(irq,0,"press clear");
    level=1009;scan();scan();get(B+28,'h201);
    put(B+48,2);level=1008;scan();get(B+28,'h201);
    level=0;scan();get(B+28,0);get(B+36,'h201);eq(irq,1,"release irq");
    put(B+36,-1);eq(irq,0,"release clear");
    put(B+48,4);put(B+12,2);drop=1;level=1100;
    late=1;scan();late=0;get(B+40,1);eq(irq,1,"timeout irq");get(B+64,0);get(B+100,1109);
    put(B+40,1);eq(irq,0,"timeout clear");drop=0;
    scan();get(B+28,'h200);scan();get(B+28,'h201);
    scan(2);get(B+28,0);get(B+128,1100);get(B+36,0);
    put(B+4,1);put(B+12,0);latency=1;put(B+48,8);scan();get(B+40,0);
    eq(irq,1,"done irq");put(B+44,1);eq(irq,0,"done clear");
    put(B+8,9);n=requests;put(B,4);get(B,4);
    while(requests<n+4) tick();eq(spacing,12,"period");put(B,0);
    n=requests;repeat(30) tick();eq(requests,n,"auto stop");
    // Clear PRESS on the same edge as an incoming press. Hardware wins.
    put(B+32,-1);put(B+20,0);put(B+12,10);latency=7;level=1200;
    put(B,1);
    while(cycle-lastStart<5) tick();
    wa=B+32;wd=1;mask=1;aw=1;w=1;tick();aw=0;w=0;
    eq(valid,1,"W1C coincides with response");tick();br=1;tick();br=0;
    get(B+32,1);get(B+28,1);
    put(B+12,60);latency=40;put(B+4,5);n=requests;put(B,1);
    get(B+24,'h3ff0001);put(B+4,2);put(B,2);
    while(busy) tick();eq(requests,n+2,"busy trigger ignored");eq(history[7:0],2,"mask snapshot");
    put(B,1);reset();get(B+24,0);get(B+44,0);eq({busy,irq,start},0,"reset");
    $display("PASS Touch %0d MHz checks=%0d requests=%0d",`MHZ,checks,requests);$finish;
  end
endmodule
