`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  bit [39:0] rise,fall;
  wire [15:0] irq,events;
  wire wake;
  AxiLite4Exti dut(`AXI,.rise(rise),.fall(fall),.irq(irq),.events(events),.wake(wake));
  localparam B=32'h40013000, IMR=B, EMR=B+4, RTSR=B+8, FTSR=B+12,
             SW=B+16, PR=B+20, SEL=B+32;
  task automatic outputs(input [15:0] q,e);
    eq({irq,events},{q,e},"IRQ/events"); eq(wake,|(q|e),"wake");
  endtask
  task automatic commit(input integer address,d,input [39:0] edges=0,
                        input [3:0] lanes=15,input [1:0] resp=0);
    wa=address; wd=d; mask=lanes; aw=1; w=1; #1; eq({awr,wr},3,"accept");
    tick(); aw=0; w=0; rise=edges; tick(); rise=0;
    eq({bv,bresp},{1'b1,resp},"commit");
  endtask
  task automatic drain;
    br=1; tick(); br=0; eq(bv,0,"response drained");
  endtask
  task automatic invalid(input integer address);
    commit(address,1,0,15,2); drain();
    ra=address; ar=1; tick(); ar=0; eq({rv,rresp},6,"read SLVERR"); eq(rd,0,"invalid data");
    rr=1; tick(); rr=0;
  endtask
  integer i,p,k;
  reg [15:0] expected;
  initial begin
    reset(); outputs(0,0);
    for(i=0;i<6;i++) get(B+4*i,0);
    for(i=0;i<16;i++) get(SEL+4*i,i);
    rise='1; fall='1; tick(); rise=0; fall=0; get(PR,0);
    invalid(B-4); invalid(B+1); invalid(B+24); invalid(B+96); invalid(B+4096);
    commit(SEL,40,0,15,2); drain(); get(SEL,0);
    commit(IMR,65536,0,15,2); drain();
    for(i=1;i<15;i++) begin commit(IMR,1,0,i,2); drain(); end
    put(IMR,-1,0); get(IMR,0);
    put(EMR,16'h8001); commit(SW,16'h8003); outputs(0,16'h8001);
    repeat(3) begin tick(); outputs(0,0); eq({bv,bresp},4,"SW held B"); end
    drain(); get(SW,0); get(PR,16'h8003);
    put(IMR,3); outputs(3,0); put(PR,2); outputs(1,0); get(PR,16'h8001);
    put(RTSR,1); commit(PR,65535,1); outputs(1,1); drain(); get(PR,1);
    put(PR,1); outputs(0,0);
    // Two lines share a pin. Consecutive hits must fire even with PR set.
    put(SEL+60,0); put(RTSR,16'h8001); put(FTSR,16'h8000);
    rise=1; tick(); outputs(1,16'h8001); tick(); outputs(1,16'h8001);
    rise=0; fall=1; tick(); outputs(1,16'h8000); fall=0; tick(); outputs(1,0);
    put(PR,65535); put(IMR,65535); put(EMR,65535);
    put(RTSR,16'h5555); put(FTSR,16'haaaa);
    for(k=0;k<40;k++) begin
      for(i=0;i<16;i++) begin
        put(SEL+4*i,(i+k)%40); get(SEL+4*i,(i+k)%40);
      end
      expected=0;
      for(p=0;p<40;p++) begin
        i=(p+40-k)%40;
        rise=40'b1<<p; tick(); rise=0;
        expected=expected | ((1<<i)&16'h5555); outputs(expected,(1<<i)&16'h5555);
        fall=40'b1<<p; tick(); fall=0;
        expected=expected | ((1<<i)&16'haaaa); outputs(expected,(1<<i)&16'haaaa);
      end
      get(PR,65535); put(PR,65535); outputs(0,0);
    end
    rise='1; fall='1; tick(); outputs(65535,65535); rise=0; fall=0;
    reset(); outputs(0,0); get(PR,0); get(SEL+60,15);
    $display("PASS EXTI %0d MHz %0d checks",`MHZ,checks); $finish;
  end
endmodule
