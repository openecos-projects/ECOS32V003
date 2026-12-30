`timescale 1ns/1ps
// Port-only smoke test for the mapped netlist, no SDF.
module gate_tb;
  bit clk,resetn,bkin,write,read,etr;
  bit [3:0] pins,itr;
  wire [6:0] dma;
  wire [3:0] other;
  wire [1:0] rresp,bresp;
  wire [2:0] ready;
  integer i,fd;
  string trace;
  bit [31:0] addr,data;
  wire [31:0] result;
  wire [3:0] main,oe;
  wire [2:0] comp,noe;
  wire bv,rv,irq,moe;
  wire [3:0] over;
  AxiLite4Atim dut(.clk(clk),.resetn(resetn),.bkin(bkin),.ch_i(pins),.itr(itr),.etr(etr),
    .dmaOver(over),.outputsEnabled(moe),.dmaTrigger(dma[6]),.dmaCom(dma[5]),.dmaCapture(dma[4:1]),.dmaUpdate(dma[0]),
    .trgo(other[3]),.irqCC(other[2]),.irqTriggerCom(other[1]),.irqUpdate(other[0]),
    .axi_r_payload_resp(rresp),.axi_b_payload_resp(bresp),.axi_aw_ready(ready[0]),.axi_w_ready(ready[1]),.axi_ar_ready(ready[2]),
    .ch_o(main),.ch_oen(oe),.chN(comp),.chNOe(noe),.irqBreak(irq),
    .axi_aw_valid(write),.axi_aw_payload_addr(addr),.axi_aw_payload_prot(3'b0),
    .axi_w_valid(write),.axi_w_payload_data(data),.axi_w_payload_strb(4'hf),.axi_b_ready(1'b1),.axi_b_valid(bv),
    .axi_ar_valid(read),.axi_ar_payload_addr(addr),.axi_ar_payload_prot(3'b0),
    .axi_r_ready(1'b1),.axi_r_valid(rv),.axi_r_payload_data(result));
  task tick; begin #5 clk=1; #5 clk=0; end endtask
  task put(input integer a,d);
    begin addr=a; data=d; write=1; tick; write=0; if(bv!==1) $fatal(1,"gate write"); end
  endtask
  initial begin
    tick; resetn=1; repeat(4) tick;
    put(36,'h80000001); read=1; tick; read=0;
    if({rv,result}!==33'h180000001) $fatal(1,"gate CNT %h",result);
    put(12,128); put(24,'h50); put(32,5); put(80,2); put(68,'hb000);
    tick; if(main!==0) $fatal(1,"gate DT early"); tick;
    if({main,comp}!==7'b0001000) $fatal(1,"gate DT %b %b",main,comp);
    #1 bkin=1; #2 bkin=0; #1;
    if({oe,noe}!==0) $fatal(1,"gate break"); tick;
    if(irq!==1) $fatal(1,"gate BIF");
    if(!$value$plusargs("trace=%s",trace)) $fatal(1,"missing trace path");
    fd=$fopen(trace,"w"); if(!fd) $fatal(1,"cannot open trace");
    for(i=0;i<2048;i++) begin
      addr=4*$urandom_range(20); data=$urandom; write=$urandom; read=$urandom;
      pins=$urandom; itr=$urandom; etr=$urandom; bkin=$urandom;
      if(i%128==0) begin resetn=0; tick; resetn=1; end
      tick;
      $fdisplay(fd,"%b",{ready,rv,bv,rv ? result:32'b0,rv ? rresp:2'b0,bv ? bresp:2'b0,main,comp,oe,noe,irq,other,dma,moe,over});
    end
    $fclose(fd); $display("PASS port-level AXI CNT DT BKIN IRQ"); $finish;
  end
endmodule
