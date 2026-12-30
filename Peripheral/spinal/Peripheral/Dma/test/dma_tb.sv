`timescale 1ns/1ps
`ifndef MHZ
`define MHZ 100
`endif
module dma_tb;
  localparam BASE=32'h40002000, RAM=32'h10000000, CH=64;
  bit clk,resetn,aw,w,ar,rr,br;
  bit [31:0] wa,wd,ra;
  bit [3:0] strb;
`ifdef EXPANDED
  bit [63:0] requests;
  bit [15:0] lost;
`else
  bit [31:0] requests;
  bit [7:0] lost;
`endif
  wire awr,wr,arr,bv,rv;
  wire [1:0] bresp,rresp;
  wire [31:0] rd;
  wire [7:0] irq;
  wire spiAbort;
  wire av,dv,rvd,rrd,ww,bb,last;
  wire [31:0] a,d,r;
  wire [3:0] lanes;
  reg [31:0] ram[0:5119];
  reg [31:0] valR,addrW,dataW,history[0:4095];
  reg [3:0] maskW;
  integer cycles=0, reads=0,writes=0,checks=0;
  bit gotA,gotD,validR,validB,freezeR,freezeB,failR,failB;
  wire acceptA=!gotA && !validB && cycles%3!=0;
  wire acceptD=!gotD && !validB && cycles%4==0;
  wire acceptR=!validR && cycles%5!=0;
  always #(500.0/`MHZ) clk=!clk;
  DmaController dut(.clk(clk),.resetn(resetn),.requests(requests),.captureLost(lost),.irq(irq),.spiAbort(spiAbort),
    .axi_aw_valid(aw),.axi_aw_ready(awr),.axi_aw_payload_addr(wa),.axi_aw_payload_prot(3'b0),
    .axi_w_valid(w),.axi_w_ready(wr),.axi_w_payload_data(wd),.axi_w_payload_strb(strb),
    .axi_b_ready(br),.axi_b_valid(bv),.axi_b_payload_resp(bresp),
    .axi_ar_valid(ar),.axi_ar_ready(arr),.axi_ar_payload_addr(ra),.axi_ar_payload_prot(3'b0),
    .axi_r_valid(rv),.axi_r_ready(rr),.axi_r_payload_resp(rresp),.axi_r_payload_data(rd),
    .mem_aw_valid(av),.mem_aw_ready(acceptA),.mem_aw_payload_addr(a),
    .mem_w_valid(ww),.mem_w_ready(acceptD),.mem_w_payload_data(d),.mem_w_payload_strb(lanes),.mem_w_payload_last(last),
    .mem_b_valid(validB&&!freezeB),.mem_b_ready(bb),.mem_b_payload_resp(failB ? 2'b10:2'b00),
    .mem_ar_valid(rvd),.mem_ar_ready(acceptR),.mem_ar_payload_addr(r),
    .mem_r_valid(validR&&!freezeR),.mem_r_ready(rrd),.mem_r_payload_data(valR),
    .mem_r_payload_last(1'b1),.mem_r_payload_resp(failR ? 2'b11:2'b00));
  reg [31:0] heldA,heldR;
  reg [36:0] heldD;
  bit stallA,stallR,stallD;
  always @(posedge clk) begin
    cycles<=cycles+1;
    if(cycles>40000) $fatal(1,"DMA timeout");
    if(!resetn) begin
      validR<=0; validB<=0; gotA<=0; gotD<=0; stallA<=0; stallD<=0; stallR<=0;
    end else begin
      if(stallA && (!av || a!==heldA)) $fatal(1,"AW unstable");
      if(stallR && (!rvd || r!==heldR)) $fatal(1,"AR unstable");
      if(stallD && (!ww || {last,lanes,d}!==heldD)) $fatal(1,"W unstable");
      stallA<=av&&!acceptA; stallD<=ww&&!acceptD; stallR<=rvd&&!acceptR;
      heldA<=a; heldD<={last,lanes,d}; heldR<=r;
      if(rvd&&acceptR) begin
        valR <= (r>=RAM && r<RAM+'h5000) ? ram[(r-RAM)>>2] : 32'h89abcdef;
        validR<=1; reads<=reads+1;
      end
      if(validR&&!freezeR&&rrd) validR<=0;
      if(av&&acceptA) begin addrW<=a; gotA<=1; end
      if(ww&&acceptD) begin dataW<=d; maskW<=lanes; gotD<=1; if(!last) $fatal(1,"not single beat"); end
      if(gotA&&gotD) begin
        gotA<=0; gotD<=0; validB<=1; history[writes]<=addrW; writes<=writes+1;
        if(!failB && addrW>=RAM && addrW<RAM+'h5000)
          for(integer k=0;k<4;k++) if(maskW[k]) ram[(addrW-RAM)>>2][k*8+:8]<=dataW[k*8+:8];
      end
      if(validB&&!freezeB&&bb) validB<=0;
    end
  end
  task automatic eq(input [31:0] got,expected,input string msg);
    if(got!==expected || ^got===1'bx) $fatal(1,"cycle %d %s got %h expected %h",cycles,msg,got,expected);
    checks++;
  endtask
  task automatic reset;
    resetn=0; requests=0; lost=0; aw=0; w=0; ar=0; rr=0; br=0; freezeR=0; freezeB=0; failR=0; failB=0;
    repeat(3) @(negedge clk); resetn=1; @(negedge clk); eq(irq,0,"reset");
  endtask
  task automatic put(input integer off,input [31:0] value,input [3:0] st=15,input [1:0] resp=0);
    wa=BASE+off; wd=value; strb=st;
    fork
      begin repeat($urandom_range(2)) @(negedge clk); aw=1; do @(posedge clk); while(!awr); @(negedge clk); aw=0; end
      begin repeat($urandom_range(2)) @(negedge clk); w=1; do @(posedge clk); while(!wr); @(negedge clk); w=0; end
    join
    while(!bv) @(negedge clk);
    repeat(2) begin eq({bv,bresp},{1'b1,resp},"B held"); @(negedge clk); end
    br=1; @(negedge clk); br=0;
  endtask
  task automatic get(input integer off,input [31:0] value,input [1:0] resp=0);
    ra=BASE+off; ar=1; do @(posedge clk); while(!arr); @(negedge clk); ar=0;
    repeat(2) begin eq({rv,rresp},{1'b1,resp},"R held"); eq(rd,value,$sformatf("reg %h",off)); @(negedge clk); end
    rr=1; @(negedge clk); rr=0;
  endtask
  task automatic setup(input integer ch,count,pa,ma,sel,ctrl);
    integer x;
    x=CH+32*ch; put(x+4,count); put(x+8,pa); put(x+12,ma); put(x+16,sel); put(x,ctrl);
  endtask
  task automatic settle;
    repeat(180) @(negedge clk);
  endtask
  integer i,j,n,beforeW,beforeR;
  initial begin
    // An explicit assertion edge also resets flops behind inactive synthesized clock gates.
    resetn=1; #1 resetn=0; #1;
    reset; get(28,'h444d0100); get(32,0,2); put(65,1,15,2); get('h140,0,2);
    put(CH+8,'h11223344); put(CH+8,'hff77aa55,5); get(CH+8,'h11773355);
    ram[0]='h12345678; ram[1]='h90abcdef; ram[2]='h7f800102;
    // All 8/16/32-bit source and target widths, including dissimilar lanes.
    for(i=0;i<3;i++) for(j=0;j<3;j++) begin
      integer src,dst,mask,expectData,copy;
      src=4-(1<<i); dst=4-(1<<j); mask='hffffffff >> (32-8*(1<<j));
      copy=(ram[0]>>(8*src)) & ('hffffffff >> (32-8*(1<<i)));
      ram[16]='h5a5a5a5a;
      expectData=(ram[16]&~(mask<<(8*dst)))|((copy&mask)<<(8*dst));
      setup(0,1,RAM+src,RAM+64+dst,0,3+(i<<8)+(j<<10));
      settle; eq(ram[16],expectData,"lane"); get(0,1); eq(irq,1,"TC irq"); put(4,1); eq(irq,0,"clear");
    end
    setup(0,8,RAM+1,RAM+65,0,'hc7); settle; get(0,3); get(CH+4,0);
    eq(ram[17],ram[1],"byte increment"); put(4,3);
    $display("PASS MMIO stalls, TC/HT, byte lanes and width conversion");
    beforeW=writes; beforeR=reads;
    // Former PSRAM endpoints must fail before either memory or MMIO is touched.
    setup(0,1,'h30000000,RAM,0,'ha09); settle; get(CH+24,3);
    setup(0,1,RAM,'h307ffffc,0,'ha09); settle; get(CH+24,3);
    setup(0,1,'h30001000,RAM,20,'ha19); settle; get(CH+24,3);
    setup(0,1,'h40001004,'h30000000,1,9); settle; get(CH+24,3);
    eq(reads,beforeR,"reserved window read"); eq(writes,beforeW,"reserved window write");
    setup(0,1,RAM,BASE,0,'ha09); settle; get(CH+24,3); eq(irq,1,"self access");
    setup(0,1,RAM+1,RAM+128,0,'ha09); settle; get(CH+24,2);
    setup(0,0,RAM,RAM+128,0,'ha09); settle; get(CH+24,1);
    setup(0,1,RAM,'h20000000,0,'ha09); settle; get(CH+24,3);
    setup(0,1,'h40001004,RAM+'h5000,1,9); settle; get(CH+24,3);
    setup(0,1,'h40003000,RAM,13,'ha09); settle; get(CH+24,3);
    setup(0,1,RAM,RAM+128,30,'ha09); settle; get(CH+24,3);
    setup(0,1,RAM,RAM+128,22,'ha09); settle; get(CH+24,3);
    setup(0,1,'h40004034,RAM,20,'ha09); settle; get(CH+24,3);
    setup(0,1,'h40000000,RAM,21,'ha19); settle; get(CH+24,3);
    eq(writes,beforeW,"invalid destination"); eq(reads,beforeR,"no source consumption");
    failR=1; setup(0,1,RAM,RAM+128,0,'ha09); settle; get(CH+24,4); eq(writes,beforeW,"read error inhibits write");
    failR=0; failB=1; setup(0,1,RAM,RAM+128,0,'ha09); settle; get(CH+24,5); get(CH+4,1); failB=0;
    $display("PASS address guard, configuration and AXI faults");
    reset; beforeW=writes;
    setup(0,3,RAM,RAM+128,20,'hac1); setup(1,3,RAM,RAM+144,21,'hac1);
    repeat(12) @(negedge clk); eq(writes,beforeW,"matrix waits for event");
    requests[21:20]=3; repeat(3) @(negedge clk); requests=0; settle;
    eq(writes,beforeW+6,"adjacent event requests"); get(CH+4,0); get(CH+36,0);
    reset; beforeW=writes;
    for(i=0;i<8;i++) setup(i,2,RAM,RAM+128+4*i,13,'ha03);
    requests[13]=1; repeat(2) @(negedge clk); requests=0;
    repeat(400) @(negedge clk); eq(writes-beforeW,16,"pulse count"); eq(irq,255,"all IRQs");
    for(i=0;i<16;i++) eq(history[beforeW+i],RAM+128+4*(i%8),"RR order");
    get(0,'h33333333); put(4,'hffffffff); get(0,0);
    setup(0,1,RAM,RAM+128,7,'ha01); setup(1,1,RAM,RAM+132,7,'h3a01);
    beforeW=writes; requests[7]=1; @(negedge clk); requests=0; settle;
    eq(history[beforeW],RAM+132,"priority"); eq(history[beforeW+1],RAM+128,"low priority");
    $display("PASS all eight channels, RR and priority");
    // 64 rounds under independent AR, AW and W stalls. Every channel wraps
    // a four-word destination 16 times, with a shared periodic trigger.
    reset;beforeW=writes;
    for(i=0;i<8;i++) setup(i,4,RAM,RAM+256+16*i,7,'hae3);
    repeat(64) begin
      requests[7]=1;@(negedge clk);requests=0;repeat(159) @(negedge clk);
    end
    settle;eq(writes-beforeW,512,"circular service count");
    for(i=0;i<512;i++) eq(history[beforeW+i],RAM+256+16*(i%8)+4*((i/8)%4),"round robin wrap");
    for(i=0;i<8;i++) begin get(CH+32*i+4,4);get(CH+32*i+24,0);put(CH+32*i,0);end
    get(0,'h33333333);eq(irq,255,"circular IRQ retention");put(4,-1);eq(irq,0,"circular clear");
    $display("PASS 512 circular transfers, eight channels, 16 wraps each");
    reset; beforeW=writes; setup(0,2,RAM,RAM+128,31,'hae7);
    put(20,1); settle; get(CH+4,1); get(0,2); put(20,1); settle; get(CH+4,2); get(0,3);
    put(20,1); settle; eq(history[beforeW+2],RAM+128,"circular wrap"); put(CH,0);
    reset; beforeW=writes; freezeR=1; setup(0,16,RAM,RAM+128,19,'h8a81);
    requests[19]=1; repeat(12) @(negedge clk); requests=0;
    get(0,8); eq(irq,1,"queue overflow"); freezeR=0; settle; eq(writes-beforeW,8,"inflight + seven queued");
    put(CH,0); reset; freezeB=1; beforeW=writes;
    setup(0,8,RAM,RAM+128,0,'hac1); wait(validB); @(negedge clk);
    put(CH,0); put(CH+12,RAM+256); get(CH+12,RAM+128); get(12,256);
    freezeB=0; settle; get(12,0); get(CH+4,7); eq(writes-beforeW,1,"drain once");
    reset; setup(0,1,'h40001004,RAM+128,1,1); setup(1,1,'h40001004,RAM+136,1,9); settle;
    get(CH+32+24,1); requests[1]=1; settle; requests=0; get(CH+4,0);
    $display("PASS circular SW requests, overflow, drain and duplicate request guard");
    // No owner for paired TX, then unpaired TX. The latter must still work on its own.
    reset; beforeW=writes; requests[4]=1;
    setup(1,1,'h40005008,RAM,4,'h4019); settle; get(CH+32+24,6); eq(writes,beforeW,"TX missing peer");
    setup(1,1,'h40005008,RAM,4,'h19); settle; get(CH+32+24,0); eq(writes,beforeW+1,"standalone TX");
    for(i=0;i<3;i++) begin
      reset; beforeW=writes;
      setup(0,4,'h40005008,RAM+128,3,'h89); setup(1,4,'h40005008,RAM,4,'h4099);
      if(i==0) begin failR=1; requests[3]=1; end
      if(i==1) begin failB=1; requests[4]=1; end
      if(i==2) put(CH,0);
      settle; get(12,0); get(CH+24,i==0?4:i==1?6:0); get(CH+32+24,i==1?5:6);
      get(0,i==2?'h40:'h44); eq(writes-beforeW,i==1?1:0,"pair fault/stop");
    end
    // Stop RX while its paired TX is stalled before DATA. Keep abort through the write response.
    reset; freezeR=1; freezeB=1;
    setup(0,2,'h40005008,RAM+128,3,'h81); setup(1,2,'h40005008,RAM,4,'h4091);
    requests[4]=1; wait(validR); @(negedge clk); requests=0; put(CH,0);
    get(CH+32+24,6); eq(spiAbort,1,"abort pending TX read");
    freezeR=0; wait(validB); @(negedge clk); eq(spiAbort,1,"abort pending TX write");
    freezeB=0; settle; get(12,0); eq(spiAbort,0,"abort released");
    // Every CCR is a single-consumer resource, even across trigger sources.
    for(i=0;i<8;i++) begin
      reset; n=i<4 ? 8+i : 14+i-4;
      j=(i<4?'h40004034:'h40008034)+4*(i%4);
      setup(0,2,j,RAM+128,n,'ha81); setup(1,2,j,RAM+136,n,'ha89);
      get(CH+32+24,1); get(12,1); get(0,'h40); eq(irq,2,"CCR conflict");
      put(4,-1); put(CH+32+16,31); put(CH+32,'ha81); get(CH+32+24,1);
      put(4,-1); put(CH+32,'ha91); // a write to the same CCR, not a second read
      setup(2,2,j^'hc000,RAM+144,n,'ha81); // same offset, other timer
      setup(3,2,(j&'hfffff000)+'h34+4*((i+1)%4),RAM+152,n,'ha81);
      settle; get(12,15); get(0,0);
    end
    reset; freezeB=1; setup(0,2,'h40004034,RAM+128,8,'ha81);
    requests[8]=1; @(negedge clk); requests=0; wait(validB); @(negedge clk);
    put(CH,0); setup(1,2,'h40004034,RAM+136,31,'ha81); get(CH+32+24,1); get(12,256);
    freezeB=0; settle; put(4,-1); put(CH+32,'ha81); settle; get(12,2); get(CH+32+24,0);
    $display("PASS SPI abort through drain, CCR exclusion, independent targets and reuse");
    // Inject loss in the two pre-AR states after a grant. Neither should
    // consume a peripheral read or touch the destination.
    for(i=0;i<2;i++) begin
      reset; setup(0,1,'h40004034,RAM+128,8,'ha09);repeat(12) @(negedge clk);
      beforeR=reads;beforeW=writes;requests[8]=1;@(negedge clk);requests=0;
      repeat(1+i) @(negedge clk);lost=1;@(negedge clk);lost=0;settle;
      get(CH+24,7);get(CH+4,1);eq(reads,beforeR,"pre-AR loss read");eq(writes,beforeW,"pre-AR loss write");
    end
`ifndef EXPANDED
    get(36,0,2);put(CH+16,33);get(CH+16,1);
`endif
    // Check all 8 capture lanes. Loss in the last item's B stall must suppress TC.
    for(i=0;i<8;i++) begin
      reset; freezeB=1; n=i<4 ? 8+i : 14+i-4;
      setup(0,1,(i<4?'h40004034:'h40008034)+4*(i%4),RAM+128,n,'ha09);
      requests[n]=1; @(negedge clk); requests=0; wait(validB); @(negedge clk);
      lost[(i+1)%8]=1; @(negedge clk); lost=0; get(0,0);
      lost[i]=1; @(negedge clk); lost=0; get(12,256); eq(irq,1,"loss irq");
      freezeB=0; settle; get(CH+24,7); get(0,4); get(CH+4,1); get(12,0);
    end
    reset; beforeR=reads; setup(0,1,'h40007034,RAM+128,14,'ha09); settle;
    get(CH+24,3); eq(reads,beforeR,"SysTick window protected");
    $display("PASS paired SPI fault propagation, stop, TX-only, timer loss and SysTick guard");
`ifdef EXPANDED
    `include "dma_extended.svh"
`endif
    $display("PASS DMA checks=%d cycles=%d",checks,cycles); $finish;
  end
endmodule
