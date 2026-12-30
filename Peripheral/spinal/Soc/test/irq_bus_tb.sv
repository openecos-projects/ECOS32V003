`timescale 1ns/1ps
module irq_bus_tb;
  localparam P=32'he1000000, EN=P+'h2000, IP=P+'h1000, TH=P+'h200000, CL=TH+4, T=32'he0001000;
  bit clk, reset, av,wv,br,ar,rr,last;
  bit [31:0] src,wa,wd,ra;
  bit [7:0] al,rl;
  bit [2:0] asize,rsize;
  bit [3:0] mask;
  wire eip,sip,tip,awready,wready,bv,arready,rv,rlast;
  wire [31:0] rd;
  wire [1:0] bresp,rresp;
  darch_irq_flat #(.SYS_CLOCK_MHZ(`MHZ)) dut(.clock(clk),.reset(reset),.sources(src),.eip(eip),.sip(sip),.tip(tip),
    .axi_aw_valid(av),.axi_aw_ready(awready),.axi_aw_payload_addr(wa),.axi_aw_payload_len(al),.axi_aw_payload_size(asize),.axi_aw_payload_burst(2'd1),
    .axi_w_valid(wv),.axi_w_ready(wready),.axi_w_payload_last(last),.axi_w_payload_data(wd),.axi_w_payload_strb(mask),
    .axi_b_valid(bv),.axi_b_ready(br),.axi_b_payload_resp(bresp),
    .axi_ar_valid(ar),.axi_ar_ready(arready),.axi_ar_payload_addr(ra),.axi_ar_payload_len(rl),.axi_ar_payload_size(rsize),.axi_ar_payload_burst(2'd1),
    .axi_r_valid(rv),.axi_r_ready(rr),.axi_r_payload_resp(rresp),.axi_r_payload_data(rd),.axi_r_payload_last(rlast));
  always #(500.0/`MHZ) clk=!clk;
  task automatic step; @(posedge clk); #1; endtask
  task automatic put(input [31:0] addr,value,input [1:0] resp=0,input [3:0] strb=15,input integer len=0);
    begin
      wa=addr; al=len[7:0]; asize=2; wd=value; mask=strb; last=len==0;
      wv=1; step(); av=1; while(!awready) step(); step(); av=0;
      for(integer i=0;i<=len;i++) begin
        last=i==len; while(!wready) step(); step();
      end
      wv=0; wait(bv); #1;
      repeat(4) begin
        if({bv,bresp,awready,wready}!=={1'b1,resp,2'b0}) $fatal(1,"B %h resp %h",addr,bresp);
        step();
      end
      br=1; step(); br=0;
    end
  endtask
  task automatic get(input [31:0] addr,value,input [1:0] resp=0,input integer len=0,input [2:0] size=2);
    begin
      ra=addr; rl=len[7:0]; rsize=size; ar=1; while(!arready) step(); step(); ar=0;
      for(integer i=0;i<=len;i++) begin
        wait(rv); #1;
        repeat(3) begin
          if({rv,rresp,rd,rlast,arready}!=={1'b1,resp,value,i==len,1'b0}) $fatal(1,"R %h data %h resp %h last %b",addr,rd,rresp,rlast);
          step();
        end
        rr=1; step(); rr=0;
      end
    end
  endtask
  initial begin
    reset=1; repeat(4) step(); reset=0;
    if({eip,sip,tip}!==0) $fatal(1,"reset");
    repeat(10*`MHZ) step(); get(T,10); get(T+4,0);
    put(T,1,2); put(T+16,1,2,1); get(T+16,0); put(T+16,1);
    if(!sip) $fatal(1,"MSIP"); put(T+16,0);
    put(T+8,1); put(T+12,0); if(!tip) $fatal(1,"MTIP"); put(T+12,-1);
    get(T+20,0,3); put(P+128,4,3); put(IP,0,2); get(P+5,0,2);
    put(P+4,2); put(P+8,4); put(P+12,4); put(TH,4);
    src=15; step(); src=0; get(IP,14); put(EN,14);
    if(eip) $fatal(1,"threshold equality");
    put(TH,3); if(!eip) $fatal(1,"threshold release");
    get(CL,0,2,3); get(CL,0,2,0,1); get(IP,14);
    get(CL,2); get(CL,3); if(eip) $fatal(1,"low priority masked");
    // Claim ignores the notification threshold, tie goes to lower ID.
    get(CL,1); get(CL,0); put(TH,0); src=4; step();
    put(CL,34,2); put(CL,2,2,3); put(CL,2,2,15,2); get(IP,0);
    put(CL,2); step(); get(IP,4); src=0; get(CL,2); put(CL,2);
    fork put(T+16,1); get(EN,14); join
    if(!sip || tip || eip) $fatal(1,"concurrent read/write");
    // Abort an incomplete write and a stalled read with synchronous reset.
    av=1; wa=EN; step(); av=0; ar=1; ra=EN; step(); ar=0; wait(rv); #1;
    reset=1; repeat(3) step(); reset=0; step();
    if({rv,bv,wready,sip,tip,eip}!==0) $fatal(1,"stale transaction");
    get(EN,0); get(IP,0); get(T+8,-1);
    // Stress all native PLIC slots, including bit 31 and reserved ID zero.
    // Only 1..18 have peripheral connections in the SoC.
    for(integer id=1;id<32;id++) put(P+4*id,7);
    put(EN,32'hfffffffe); src=32'hffffffff; step(); src=0;
    get(IP,32'hfffffffe);
    for(integer id=1;id<32;id++) begin
      if(eip!==1) $fatal(1,"missing PLIC slot %0d",id);
      get(CL,id); put(CL,id);
    end
    get(IP,0); get(CL,0); if(eip!==0) $fatal(1,"PLIC did not drain");
    // Single-hart priority ceiling. Completing the nested source must not
    // re-enable the outer source while its level remains asserted.
    put(P+4,2);put(P+8,6);put(P+12,2);put(EN,14);
    src=2;step();get(CL,1);put(TH,2);src=10;step();
    if(eip) $fatal(1,"equal priority preempted");
    src=14;step();if(!eip) $fatal(1,"missed nested IRQ");get(CL,2);
    src=2;put(CL,2);get(IP,8);put(TH,0);get(CL,3);put(CL,3);
    get(CL,0);put(CL,1);step();src=0;get(CL,1);put(CL,1);get(CL,0);
    // Place MTIME just before wrap in simulation. All subsequent increments,
    // comparison and reads go through the production counter and bridge.
    put(T+8,1);put(T+12,1);
    @(negedge clk);dut.clint.mtime=64'h00000000_ffffffff;dut.clint.latency=0;
    get(T+4,0);get(T,32'hffffffff);if(tip) $fatal(1,"early deadline");
    wait(dut.clint.mtime==64'h100000000);#1;if(tip) $fatal(1,"early wrap");
    get(T+4,1);get(T,0);wait(dut.clint.mtime==64'h100000001);#1;
    if(!tip) $fatal(1,"missed 64-bit deadline");
    put(T+8,-1);put(T+12,2);put(T+8,0);if(tip) $fatal(1,"unsafe compare update");
    $display("PASS nested PLIC priority ceiling, level retrigger and CLINT low-word rollover");
    $display("PASS IRQ bridge %0d MHz priority, threshold, claim, completion, illegal accesses, backpressure, reset",`MHZ);
    $finish;
  end
  initial #100000 $fatal(1,"timeout");
endmodule
