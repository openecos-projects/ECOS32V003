`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  bit [7:0] wakeSources;
  bit cpuIdle,dmaBusy,serialBusy,outputsEnabled,pvdLow,powerGood;
  wire dbp,backupReset,wake,irq,sleepGrant,stopGrant,standbyGrant;
  wire [2:0] grant={standbyGrant,stopGrant,sleepGrant};
  AxiLite4Pwr dut(`AXI,.*);
  localparam B=32'h40016000, CR=B, WKEN=B+4, REQ=B+8, SR=B+12,
             CAUSE=B+16, BDRST=B+20, KEY=32'hbacc0001;
  task automatic commit(input integer address,d,input [3:0] lanes=15,
                        input [1:0] resp=0,input [7:0] hits=0);
    wa=address; wd=d; mask=lanes; aw=1; w=1; #1; eq({awr,wr},3,"accept");
    tick(); aw=0; w=0; wakeSources=hits; tick(); wakeSources=0;
    eq({bv,bresp},{1'b1,resp},"commit");
  endtask
  task automatic drain;
    br=1; tick(); br=0; eq(bv,0,"B drained");
  endtask
  task automatic reject(input integer address,d,input [3:0] lanes=15);
    commit(address,d,lanes,2); eq(backupReset,0,"reject command"); drain();
  endtask
  task automatic invalid(input integer address);
    reject(address,1);
    ra=address; ar=1; tick(); ar=0; eq({rv,rresp},6,"read SLVERR"); eq(rd,0,"invalid data");
    rr=1; tick(); rr=0;
  endtask
  integer i,m;
  initial begin
    powerGood=1; reset(); eq({grant,wake,irq,dbp,backupReset},0,"reset");
    get(CR,0); get(WKEN,255); get(REQ,0); get(SR,8); get(CAUSE,0); get(BDRST,0);
    invalid(B-4); invalid(B+1); invalid(B+24); invalid(B+4096);
    reject(CR,4); reject(WKEN,256); reject(REQ,3); reject(REQ,5); reject(REQ,6);
    reject(REQ,7); reject(REQ,8); reject(CAUSE,1024); reject(SR,0);
    reject(BDRST,KEY); put(CR,1); eq(dbp,1,"DBP"); reject(BDRST,KEY^1);
    for(i=1;i<15;i++) begin reject(BDRST,KEY,i); reject(CR,0,i); end
    put(CR,0,0); eq(dbp,1,"empty strobe");
    commit(BDRST,KEY); eq(backupReset,1,"reset pulse");
    repeat(4) begin tick(); eq({backupReset,bv,bresp},4,"one pulse with stalled B"); end
    drain(); get(BDRST,0); put(CR,2); eq(dbp,0,"relock"); reject(BDRST,KEY);

    // All sources including PLIC can wake without creating a PWR IRQ.
    for(i=0;i<8;i++) begin
      put(WKEN,1<<i); wakeSources=~(1<<i); tick(); eq(wake,0,"masked");
      wakeSources=255; #1; eq(wake,1,"immediate wake"); tick(); wakeSources=0;
      get(CAUSE,1<<i); get(SR,'h809); eq(irq,0,"no feedback");
      put(REQ,2); get(REQ,0); put(CAUSE,1<<i); eq(wake,0,"ack");
    end
    put(WKEN,255); commit(CAUSE,255,15,0,'ha5); drain(); get(CAUSE,'ha5);
    put(CAUSE,5); get(CAUSE,'ha0); put(CAUSE,255);
    commit(REQ,4,15,0,1); drain(); get(REQ,0); put(CAUSE,1);

    for(m=1;m<=4;m=m*2) begin
      cpuIdle=0; put(REQ,m); eq(grant,0,"active CPU"); get(REQ,m);
      cpuIdle=1;
      for(i=0;i<8;i++) begin
        {dmaBusy,serialBusy,outputsEnabled}=i; #1;
        eq(grant,(i==0 || m==1)?m:0,"busy interlock"); tick();
      end
      {dmaBusy,serialBusy,outputsEnabled}=0; tick(); eq(grant,m,"grant");
      ra=SR; ar=1; #1; eq(grant,0,"AR inhibits grant"); tick(); ar=0;
      cpuIdle=0; tick(); eq(rd,24+(m<<8),"SR snapshot"); cpuIdle=1; tick();
      eq({rv,rresp,grant},32,"R stall"); rr=1; tick(); rr=0; eq(grant,m,"resume");
      wa=CR; aw=1; tick(); aw=0; tick(); eq(grant,0,"AW pending");
      wd=2; mask=15; w=1; tick(); w=0; tick(); eq(grant,0,"B stall"); drain();
      eq(grant,m,"resume after B"); wakeSources=16; #1; eq({wake,grant},8,"wake wins");
      tick(); wakeSources=0; put(CAUSE,16); get(REQ,0); eq(grant,0,"no re-entry");
    end
    put(REQ,4); put(REQ,0); eq(grant,0,"cancel");
    put(CR,0); put(REQ,2); pvdLow=1; tick(); eq(grant,2,"PVD first stage");
    tick(); eq({wake,grant},8,"PVD synchronized"); tick(); eq(irq,0,"IRQ disabled");
    get(SR,'h81f); put(CR,2); eq(irq,1,"PVD IRQ"); put(CAUSE,256); eq(irq,1,"low persists");
    pvdLow=0; repeat(3) tick(); eq(irq,1,"latched IRQ"); get(CAUSE,256);
    put(CAUSE,256); eq({wake,irq},0,"clear PVD");
    put(REQ,4); powerGood=0; tick(); eq(grant,4,"PG first stage"); tick();
    eq({wake,grant},8,"power failure"); tick(); get(CAUSE,512); eq(irq,0,"PG no IRQ");
    powerGood=1; repeat(3) tick(); put(CAUSE,512); get(REQ,0);
    powerGood=0; reset(); get(CAUSE,512); powerGood=1; cpuIdle=0;
    put(CR,3); reset(); get(CR,0); get(CAUSE,0); get(SR,8);
    $display("PASS PWR %0d MHz %0d checks",`MHZ,checks); $finish;
  end
endmodule
