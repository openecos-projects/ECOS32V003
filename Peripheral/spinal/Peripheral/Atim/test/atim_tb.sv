`timescale 1ns/1ps
module atim_tb;
  bit clk, resetn, etr, bkin, aw, w, ar, br, rr;
  bit [3:0] pins, itr, strb;
  bit [31:0] wa, ra, wd;
  wire awr, wr, arr, bv, rv, trgo;
  wire [1:0] resp, rresp;
  wire [31:0] rd;
  wire [3:0] outp, oe, irq;
  wire [2:0] negp, noe;
  wire [6:0] dma;
  AxiLite4Atim dut(.clk(clk),.resetn(resetn),.ch_i(pins),.ch_o(outp),.ch_oen(oe),.chN(negp),.chNOe(noe),
    .etr(etr),.bkin(bkin),.itr(itr),.trgo(trgo),.irqBreak(irq[3]),.irqUpdate(irq[0]),.irqTriggerCom(irq[2]),.irqCC(irq[1]),
    .dmaTrigger(dma[6]),.dmaCom(dma[5]),.dmaCapture(dma[4:1]),.dmaUpdate(dma[0]),
    .axi_aw_valid(aw),.axi_aw_ready(awr),.axi_aw_payload_addr(wa),.axi_aw_payload_prot(3'b0),
    .axi_w_valid(w),.axi_w_ready(wr),.axi_w_payload_data(wd),.axi_w_payload_strb(strb),
    .axi_ar_valid(ar),.axi_ar_ready(arr),.axi_ar_payload_addr(ra),.axi_ar_payload_prot(3'b0),
    .axi_b_ready(br),.axi_b_valid(bv),.axi_b_payload_resp(resp),.axi_r_ready(rr),.axi_r_valid(rv),
    .axi_r_payload_resp(rresp),.axi_r_payload_data(rd));
  localparam CR1=0, CR2=4, SMCR=8, DIER=12, SR=16, EGR=20, CCM1=24, CCM2=28, CCER=32,
    CNT=36, PSC=40, ARR=44, RCR=48, CCR1=52, CCR2=56, CCR3=60, CCR4=64, BDTR=68, DCR=72, DMAR=76, DT=80;
  integer checks=0, cycles=0;
  realtime halfPeriod;
  task automatic eq(input [31:0] got, expected, input string label);
    begin
      if(got !== expected || ^got === 1'bx) $fatal(1,"cycle %0d %s got %h expected %h",cycles,label,got,expected);
      checks++;
    end
  endtask
  task automatic tick;
    begin #(halfPeriod) clk=1; #(halfPeriod) clk=0; cycles++; end
  endtask
  task automatic rst;
    begin
      resetn=0; bkin=0; pins=0; etr=0; itr=0; br=1; rr=1; aw=0; w=0; ar=0;
      tick; resetn=1; repeat(4) tick;
      eq(dut.core_sr,0,"reset status"); eq({oe,noe},0,"reset outputs");
    end
  endtask
  task automatic store(input integer addr, input [31:0] data, input [3:0] st, input [1:0] error);
    begin
      aw=1; w=1; wa=addr; wd=data; strb=st; #0;
      eq({awr,wr},3,"write ready"); tick; aw=0; w=0;
      eq({bv,resp},{1'b1,error},$sformatf("write %h",addr));
    end
  endtask
  task automatic put(input integer addr, input [31:0] data);
    store(addr,data,15,0);
  endtask
  task automatic get(input integer addr, input [31:0] expected);
    begin
      ar=1; ra=addr; #0; eq(arr,1,"read ready"); tick; ar=0;
      eq({rv,rresp},4,"read response"); eq(rd,expected,$sformatf("read %h",addr));
    end
  endtask
  task automatic bus_tests;
    integer i;
    begin
      rst; get(ARR,'1); get(CNT,0);
      wa=CNT; aw=1; tick; aw=0; wa=0; repeat(3) tick; eq(bv,0,"AW alone");
      wd='h12345678; strb=15; w=1; tick; w=0; br=0; #0;
      repeat(3) begin tick; eq({bv,resp,awr,wr},16,"B held"); end
      br=1; tick; get(CNT,'h12345678);
      wd='hffee0000; strb=12; w=1; tick; w=0; wd=0; tick;
      wa=CNT; aw=1; tick; aw=0; get(CNT,'hffee5678);
      store(CNT,0,0,0); get(CNT,'hffee5678);
      rr=0; put(CNT,3); repeat(3) begin tick; eq(rd,'hffee5678,"R held"); eq({rv,arr},2,"no AR under stall"); end
      rr=1; tick; store(CNT+1,42,15,2); store('h1000,1,15,2); get(CNT,3);
      ar=1; ra=84; tick; ar=0; eq({rv,rresp},6,"read SLVERR");
      put(DCR,'h10d); put(DMAR,'h80000001); put(DMAR,12); get(CCR1,'h80000001); get(CCR2,12);
      ar=1; ra=DMAR; put(DMAR,34); ar=0; eq(rd,'h80000001,"DMAR read first"); get(DMAR,'h80000001); get(DMAR,34);
      put(DCR,'h1100); for(i=0;i<18;i++) begin get(DMAR,i==9 ? 3 : i==11 ? '1 : i==13 ? 'h80000001 : i==14 ? 34 : 0); end
      eq(dut.bus_index,0,"18 items"); put(DCR,'h111); store(DMAR,0,15,2); eq(dut.bus_index,0,"invalid sequence");
      put(DCR,9); put(DMAR,99); get(DMAR,99); get(DMAR,99);
      put(DCR,'h105); store(DMAR,255,2,0); eq(dut.bus_index,0,"EGR reserved byte");
      store(DMAR,255,0,0); eq(dut.bus_index,0,"DMAR no strobe");
      put(DCR,'h110); get(DMAR,0); store(DMAR,255,1,0); eq(dut.bus_index,1,"BDTR reserved byte");
      put(DCR,'h10c); store(DMAR,255,2,0); eq(dut.bus_index,0,"RCR reserved byte");
      put(CCM1,1); put(CNT,'h80000001); put(EGR,2); put(DCR,13); get(DMAR,'h80000001);
      eq(dut.core_sr[1],0,"DMAR capture snapshot"); put(CCM1,0);
      put(DIER,'h7fff); put(EGR,255); eq(dma,127,"all DMA"); eq(irq,15,"all IRQ");
      tick; eq(dma,0,"one-shot"); store(SR,0,2,0); eq(irq,15,"W0C strobe"); put(SR,0); eq(irq,0,"W0C");
      $display("PASS BUS EVT DMA");
    end
  endtask
  task automatic timer_tests;
    integer i,j;
    begin
      rst; put(CNT,'hffff); put(CR1,1); tick; eq(dut.core_cnt,'h10000,"wide increment");
      put(CNT,'hffffffff); put(CNT,123); eq(dut.core_sr,0,"T06.1"); eq(dut.core_cnt,123,"write wins");
      put(CNT,'hffffffff); store(CNT,42,0,0); eq(dut.core_cnt,0,"full rollover"); eq(dut.core_sr[0],1,"UIF");
      put(CR1,17); put(CNT,0); tick; eq(dut.core_cnt,'1,"down wrap");
      rst; put(ARR,0); put(CR1,1); repeat(5) tick; eq(dut.core_cnt,0,"ARR zero");
      for(j=1;j<=3;j++) begin
        rst; put(ARR,3); put(CCR1,1); put(DIER,512); put(CR1,1+(j<<5));
        for(i=1;i<=12;i++) begin
          tick; eq(dut.core_cnt,i%6<=3 ? i%6 : 6-i%6,"center");
          eq(dma[1],(i%6==1 && j!=1)||(i%6==5 && j!=2),"CMS compare direction");
        end
      end
      rst; put(ARR,1); put(CR1,'h61); repeat(8) begin tick; eq(dut.core_cnt,1,"ARR1 high"); tick; eq(dut.core_cnt,0,"ARR1 low"); end
      rst; put(PSC,3); put(EGR,1); put(CR1,1); repeat(3) tick; eq(dut.core_cnt,0,"PSC wait"); tick; eq(dut.core_cnt,1,"PSC tick");
      rst; put(CR1,'h82); put(ARR,9); put(EGR,1); eq(dut.core_period_active,'1,"UDIS"); put(CR1,2); eq(dut.core_period_active,9,"ARPE off");
      put(CCM1,8); put(CCR1,6); eq(dut.core_channels_0_compare_active,0,"preload"); put(CCM1,0); eq(dut.core_channels_0_compare_active,6,"PE off");
      rst; put(ARR,1); put(CR1,5); tick; put(EGR,1); eq(dut.core_sr[0],1,"T06.2 natural+UG URS");
      rst; put(ARR,1); put(RCR,7); put(EGR,1); put(DIER,256); put(CR1,1);
      for(i=1;i<=20;i++) begin tick; if(i==8) put(RCR,3); else tick; eq(dma[0],i==8 || i==16 || i==20,"T06.4"); end
      rst; put(ARR,1); put(RCR,255); put(EGR,1); put(DIER,256); put(CR1,1);
      repeat(511) begin tick; eq(dma[0],0,"RCR max"); end tick; eq(dma[0],1,"RCR max reload");
      rst; put(SMCR,6); put(ARR,1); put(CR1,9); tick; itr=1; tick;
      eq(dut.core_r1_value[0],0,"T06.6"); eq(dut.core_sr[6],1,"trigger retained"); tick; eq(dut.core_r1_value[0],0,"no queued restart");
      itr=0; tick; itr=1; tick; eq(dut.core_r1_value[0],1,"new trigger");
      $display("PASS CNT PRE T06.1/2/4/6");
    end
  endtask
  `include "inputs.svh"
  `include "outputs.svh"
  `include "collisions.svh"
  initial begin
    if(!$value$plusargs("half=%f",halfPeriod)) halfPeriod=10;
    bus_tests; timer_tests; input_tests; output_tests; collision_tests;
    $display("PASS ATIM half=%0.2f ns cycles=%0d checks=%0d",halfPeriod,cycles,checks); $finish;
  end
endmodule
