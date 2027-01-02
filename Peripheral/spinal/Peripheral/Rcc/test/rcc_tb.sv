`timescale 1ns/1ps
`ifndef MHZ
`define MHZ 50
`endif
module rcc_tb;
  localparam BASE=32'h40009000;
  bit clk, resetn, ext, wd, dma, idle, wake, lock, aw, w, br, ar, rr;
  bit [7:0] accessMask,holdMask,blockMask;
  bit [31:0] wa,ra,wdt;
  bit [3:0] st;
  wire awr,wr,bv,arr,rv,sysn,sleeping,pll;
  wire [31:0] rd;
  wire [1:0] bresp,rresp;
  wire [7:0] clocks,rst,run;
  realtime halfPeriod;
  integer checks=0,cycles=0;
  AxiLite4Rcc dut(.clk(clk),.resetn(resetn),.externalReset(ext),.watchdogReset(wd),
    .access_1(accessMask),.keepRunning(holdMask),.resetBlock(blockMask),.dmaActive(dma),
    .cpuIdle(idle),.wake(wake),.pllLock(lock),.pllEnable(pll),.systemResetn(sysn),
    .sleepGrant(sleeping),.clocks(clocks),.resetnOut(rst),.running(run),
    .axi_aw_valid(aw),.axi_aw_ready(awr),.axi_aw_payload_addr(wa),.axi_aw_payload_prot(3'b0),
    .axi_w_valid(w),.axi_w_ready(wr),.axi_w_payload_data(wdt),.axi_w_payload_strb(st),
    .axi_b_valid(bv),.axi_b_ready(br),.axi_b_payload_resp(bresp),
    .axi_ar_valid(ar),.axi_ar_ready(arr),.axi_ar_payload_addr(ra),.axi_ar_payload_prot(3'b0),
    .axi_r_valid(rv),.axi_r_ready(rr),.axi_r_payload_data(rd),.axi_r_payload_resp(rresp));
  task automatic eq(input [31:0] value, expected, input string msg);
    if(value!==expected || ^value===1'bx) $fatal(1,"cycle %d %s got=%h want=%h",cycles,msg,value,expected);
    checks++;
  endtask
  task automatic tick;
    reg [7:0] expected;
    #(halfPeriod); expected=run; clk=1; #1;
    eq(clocks,expected,"clock edge"); #(halfPeriod-1); clk=0; #0;
    eq(clocks,0,"low phase"); cycles++;
  endtask
  task automatic put(input integer offset,value,input [3:0] mask=15,input [1:0] err=0);
    wa=BASE+offset; wdt=value; st=mask;
    if(cycles%2) begin aw=1; tick; aw=0; tick; w=1; tick; w=0; end
    else begin w=1; tick; w=0; tick; aw=1; tick; aw=0; end
    tick; eq({bv,bresp},{1'b1,err},"write result");
    repeat(2) begin tick; eq({bv,bresp,awr,wr},{1'b1,err,2'b00},"write response held"); end
    br=1; tick; br=0;
  endtask
  task automatic get(input integer offset,value,input [1:0] err=0);
    ra=BASE+offset; ar=1; tick; ar=0;
    repeat(3) begin eq({rv,rresp,arr},{1'b1,err,1'b0},"read response"); eq(rd,value,"read data"); tick; end
    rr=1; tick; rr=0;
  endtask
  integer i;
  initial begin
    if(!$value$plusargs("half=%f",halfPeriod)) halfPeriod=10;
    resetn=1; #1 resetn=0; #2; eq(sysn,0,"cold assertion"); tick; resetn=1;
    repeat(3) begin tick; eq(sysn,0,"cold guard"); end
    tick; eq(sysn,1,"cold release"); get(20,1); get(44,'h52430100);
    get(48,`MHZ*1000000); put(48,1,15,2); get(52,0,2); get(1,0,2); get(4096,0,2); put(4096,0,15,2);
    put(0,0,0); put(0,0,2); get(0,255);
    for(i=0;i<8;i++) begin
      put(8,1<<i); eq(run,255^(1<<i),"gate off");
      accessMask=1<<i; tick; eq(run,255,"MMIO wake"); accessMask=0; tick;
      holdMask=1<<i; #1; eq(run,255,"busy override"); holdMask=0;
      put(4,1<<i); eq(run,255,"gate on");
      wa=BASE+12; wdt=1<<i; st=1; aw=1; w=1; tick; aw=0; w=0;
      tick; eq(rst,255^(1<<i),"local reset 1"); tick; eq(rst,255^(1<<i),"local reset 2");
      br=1; tick; br=0; eq(rst,255,"local release");
    end
    put(0,0); eq(run,0,"all gated");
    // No late edge or runt pulse when gate requests change in the high phase.
    #3 clk=1; #1 holdMask=255; #2; eq(clocks,0,"late edge"); clk=0; #2 clk=1; #1 holdMask=0; #2;
    eq(clocks,255,"short pulse"); clk=0; #2;
    accessMask=1; blockMask=2; put(12,7); get(16,3); put(16,1); get(16,2);
    accessMask=0; blockMask=0; dma=1; tick; eq(run,255,"DMA override");
    put(12,255); get(16,255); put(24,'h52535401,15,2); eq(sysn,1,"DMA refuses warm reset");
    dma=0; tick; put(16,255); get(16,0);
    // Exercise every gate mask, including full shutdown. A blocked request never queues a reset.
    for(i=0;i<256;i++) begin put(0,i); eq(run,i,"gate bitmap"); eq(rst,255,"no deferred reset"); end
    // Every combination of protected and available leaves. DMA access blocks all resets.
    for(i=0;i<256;i++) begin
      accessMask=i;blockMask=(i<<1)&255;
      put(12,255);get(16,(i&4)?255:(i|((i<<1)&255)));put(16,255);
      eq(rst,255,"no deferred local reset");
    end
    accessMask=0;blockMask=0;put(0,0);
    put(28,1); eq(pll,1,"PLL request"); lock=1; repeat(4) tick; get(28,3);
    lock=0; repeat(4) tick; get(28,5); put(28,5); get(28,1);
    put(32,1); eq(sleeping,0,"idle required"); idle=1; #1; eq(sleeping,1,"sleep grant");
    wake=1; #1; eq(sleeping,0,"wake wins"); tick; wake=0; get(32,0);
    put(20,1); get(20,0);
    // Pulse entirely between clock edges, then wait for synchronous release.
    wd=1; #2; eq(sysn,0,"asynchronous watchdog"); wd=0; #9; eq(sysn,0,"retained watchdog");
    repeat(3) begin tick; eq(sysn,0,"watchdog release delay"); end
    tick; eq(sysn,1,"watchdog release"); get(20,4); get(0,255);
    ext=1; #2; eq(sysn,0,"external reset"); ext=0; repeat(5) tick; get(20,6);
    put(24,1,15,2); put(24,'h52535401,1,2); eq(sysn,1,"bad keys");
    ra=BASE+20; ar=1; tick; ar=0;
    wa=BASE+24; wdt='h52535401; st=15; aw=1; w=1; tick; aw=0; w=0;
    repeat(8) begin tick; eq(sysn,1,"no reset under B stall"); eq(bv,1,"B pending"); end
    br=1; tick; br=0; repeat(4) begin tick; eq(sysn,1,"read drain"); eq(rd,6,"snapshot"); end
    accessMask=8; rr=1; tick; rr=0; repeat(4) begin tick; eq(sysn,1,"leaf drain"); end
    accessMask=0; tick; eq(sysn,0,"keyed reset"); repeat(7) tick; eq(sysn,1,"soft restart"); get(20,14);
    // A watchdog reset during a split write must discard the old address.
    wa=BASE+8; aw=1; tick; aw=0; wd=1; #2; wd=0; repeat(5) tick;
    wdt=255; st=1; w=1; tick; w=0; tick; eq(bv,0,"discard partial write");
    wa=BASE+4; aw=1; tick; aw=0; tick; br=1; tick; br=0; get(0,255);
    $display("PASS RCC half=%0.2f cycles=%0d checks=%0d",halfPeriod,cycles,checks); $finish;
  end
endmodule
