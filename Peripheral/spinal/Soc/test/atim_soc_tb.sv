`timescale 1ns/1ps
module atim_soc_tb;
  bit clk, resetn, stopClock;
  bit [15:0] gpio;
  bit [23:0] gpioHigh;
  wire [39:0] allPads, allOe;
  wire [15:0] pads=allPads[15:0],oe=allOe[15:0];
  wire [23:0] highIn=(allPads[39:16]&allOe[39:16])|(gpioHigh&~allOe[39:16]);
  wire [3:0] dq, drive;
  wire cs, sck;
  wire [15:0] board;
  reg [3:0] flashIn;
  reg [31:0] rom[0:4095]; // Also used by verify_memory in second_master.svh.
`ifdef SECOND_MASTER
  `include "second_master.svh"
  SocWithMaster dut(.*, .flash_sck_oen(),.flash_csn_oen(),
`else
  Soc dut(
`endif
    .clk(clk),.resetn(resetn),.boot0(1'b0),.tamper(1'b0),.gpio_i({highIn,board}),.gpio_o(allPads),.gpio_oen(allOe),
    .flash_dio_i(flashIn),.flash_dio_o(dq),.flash_dio_oen(drive),.flash_csn_o(cs),.flash_sck_o(sck),
    .flash_csn_i(1'b1),.flash_sck_i(1'b0));
  // MemoryFabric external port 1 is the shared CPU/DMA MMIO aperture.
`define MMIO dut.fabric
  mmio_monitor mmio(clk, dut.rcc_systemResetn,
    `MMIO.s_1_ar_valid, `MMIO.s_1_ar_ready, `MMIO.s_1_ar_payload_id, `MMIO.s_1_ar_payload_len,
    `MMIO.s_1_ar_payload_addr, `MMIO.s_1_ar_payload_size, `MMIO.s_1_ar_payload_burst,
    `MMIO.s_1_aw_valid, `MMIO.s_1_aw_ready, `MMIO.s_1_aw_payload_id, `MMIO.s_1_aw_payload_len,
    `MMIO.s_1_aw_payload_addr, `MMIO.s_1_aw_payload_size, `MMIO.s_1_aw_payload_burst,
    `MMIO.s_1_w_valid, `MMIO.s_1_w_ready, `MMIO.s_1_w_payload_last, `MMIO.s_1_w_payload_data, `MMIO.s_1_w_payload_strb,
    `MMIO.s_1_r_valid, `MMIO.s_1_r_ready, `MMIO.s_1_r_payload_id, `MMIO.s_1_r_payload_last,
    `MMIO.s_1_r_payload_resp, `MMIO.s_1_r_payload_data,
    `MMIO.s_1_b_valid, `MMIO.s_1_b_ready, `MMIO.s_1_b_payload_id, `MMIO.s_1_b_payload_resp, dut.rcc.mmioBusy);
`undef MMIO
  realtime halfPeriod;
  initial begin
    if(!$value$plusargs("half=%f",halfPeriod)) halfPeriod=10;
    forever #(halfPeriod) if(!stopClock) clk=!clk;
  end
  // Flash status register QE=1. Decode the six address nibbles, mode A0 and four
  // The pin model reads physical bytes independently of the RV32 word scoreboard.
  reg [7:0] flashBytes[0:16383];
  initial $readmemh("flash.hex",flashBytes);
  reg [23:0] address;
  integer quads=0, dataN=0, fetches=0, serialN=0;
  initial $readmemh("firmware.hex",rom);
  always @(posedge cs or posedge sck) begin
    if(cs) begin quads=0; dataN=0; address=0; serialN=0; end
    else if(drive==15) begin
      if(quads<6) address={address[19:0],dq};
      quads++;
    end else if(quads==8) begin
      if(dataN==4) fetches++;
      dataN++;
    end else serialN++;
  end
  always @* begin
    flashIn=serialN==15 ? 4'hf : 4'hd; // SR1.WIP=0, SR2.QE=1
    // Full-rate PHY samples on the falling edge. dataN includes the current rising edge.
    if(!cs && quads==8 && dataN>4)
      flashIn=flashBytes[address+((dataN-5)/2)] >> (dataN[0] ? 4 : 0);
  end
  wire [31:0] stage=dut.fabric.sram0.ram.mem[0];
  integer cycles=0, highs=0, lows=0, lastRise=0;
  integer deadlines=0;
  time lastDeadline;
  always @(posedge dut.cpu.clint_tip) if(stage===1) begin
    if(deadlines && $time-lastDeadline!=12000) $fatal(1,"MTIP interval %0t",$time-lastDeadline);
    lastDeadline=$time;deadlines++;
  end
  bit previous, checkedPWM;
  // Count the master's wire before the link register, not a DUT-internal event flag.
  task automatic checkCascade(input integer id);
    integer asserted, rises, expected;
    reg high, prev;
    begin
      wait(stage===id); asserted=0; rises=0; prev=0;
      while(stage===id) begin
        @(posedge clk);
        high = id<30 ? dut.atim_trgo : dut.gtim_trgo;
        if(high===1'bx) $fatal(1,"unknown TRGO stage %d",id);
        if(high) begin asserted++; if(!prev) rises++; end
        prev=high;
      end
      // ARR=1 updates, enable and forced OC1REF are uninterrupted; ARR=2 has low gaps.
      if(asserted<8 || rises!==(id%10==1 ? asserted : 1))
        $fatal(1,"TRGO pattern stage=%0d high=%0d rises=%0d",id,asserted,rises);
      expected = (id%10==2 || id%10==4) ? rises : asserted;
      if(dut.fabric.sram0.ram.mem[4]!==expected)
        $fatal(1,"cascade stage=%0d CNT=%0d expected=%0d",id,dut.fabric.sram0.ram.mem[4],expected);
      $display("PASS cascade stage=%0d TRGO high=%0d rises=%0d CNT=%0d",id,asserted,rises,expected);
    end
  endtask
  integer mode;
  integer warmResets=0, frozenCycles=0;
`ifndef SECOND_MASTER
  `include "multi.svh"
  bit stalledReset, earlyReset;
  integer launchCycle, gUpdate, aUpdate, eventWrites;
  initial begin
    wait(stage===52); repeat(4) @(negedge clk);
    if(oe[13]!==0) $fatal(1,"event pin driven");
    gpio[13]=1; repeat(5) @(negedge clk); gpio[13]=0;
    wait(stage===53);
    if(eventWrites!==2 || gUpdate!==launchCycle+17 || aUpdate!==launchCycle+33)
      $fatal(1,"event chain: start=%d g=%d a=%d writes=%d",launchCycle,gUpdate,aUpdate,eventWrites);
    $display("PASS GPIO13 -> GTIM/ATIM -> DMA20/21, delays %0d/%0d cycles",gUpdate-launchCycle,aUpdate-launchCycle);
  end
  initial begin launchCycle=0; gUpdate=0; aUpdate=0; eventWrites=0; end
  always @(negedge clk) if(stage===52) begin
    if(dut.matrix_events[0]) begin
      if(launchCycle!=0 || !dut.matrix_events[1]) $fatal(1,"GPIO fanout");
      launchCycle=cycles;
    end
    if(dut.matrix_events[2]) begin
      if(gUpdate!=0 || !dut.matrix_events[4]) $fatal(1,"GTIM fanout");
      gUpdate=cycles;
    end
    if(dut.matrix_events[3]) begin
      if(aUpdate!=0) $fatal(1,"duplicate ATIM update");
      aUpdate=cycles;
    end
    if(dut.dma.mem_b_valid && dut.dma.mem_b_ready) eventWrites++;
    if(eventWrites<2 && dut.cpu.axi_awvalid) $fatal(1,"CPU write during event chain");
  end
  integer armedAt, watchdogResets=0;
  always @(posedge dut.watchdogRequest) begin
    watchdogResets++;
    #1;
    if(dut.rcc_systemResetn!==0 || oe!==0) $fatal(1,"watchdog reset isolation");
    @(negedge clk);
    if(dut.watchdogRequest!==1) $fatal(1,"short watchdog request");
    @(posedge clk); #1;
    if(dut.watchdogRequest!==0) $fatal(1,"watchdog request did not clear");
    repeat(3) begin
      @(posedge clk); #1;
      if(dut.rcc_systemResetn!==0) $fatal(1,"short watchdog system reset");
    end
    @(posedge clk); #1;
    if(dut.rcc_systemResetn!==1) $fatal(1,"watchdog system reset stuck");
  end
  initial begin
    wait(stage===50);
    if({oe[0],pads[0]}!==2'b11) $fatal(1,"GPIO not driven before watchdog reset");
    if($test$plusargs("stallB")) begin
      force dut.gpioCtrl_axi_b_valid=0;
      do @(posedge clk); while(!(dut.gpioCtrl_axi_aw_valid && dut.gpioCtrl_axi_aw_ready));
      @(negedge clk);if({oe[0],pads[0]}!==2'b10) $fatal(1,"GPIO write not committed");
      @(negedge dut.rcc_systemResetn);
      if(!dut.watchdogRequest) $fatal(1,"stalled write reset source");
      #1 release dut.gpioCtrl_axi_b_valid;
    end else begin
      force dut.gpioCtrl_axi_r_valid=0;
      wait(dut.gpioCtrl_axi_ar_valid && dut.gpioCtrl_axi_ar_ready);
      @(negedge dut.rcc_systemResetn);
      if(!dut.watchdogRequest) $fatal(1,"stalled read reset source");
      #1 release dut.gpioCtrl_axi_r_valid;
    end
    stalledReset=1;
    wait(stage===51); wait(dut.wwdg.active); armedAt=cycles;
    @(negedge dut.rcc_systemResetn);
    if(!dut.watchdogRequest || cycles-armedAt>=4096) $fatal(1,"early refresh missed");
    earlyReset=1;
  end
`endif
  reg [31:0] frozenValue;
  always @(negedge dut.rcc_systemResetn) if(resetn && cycles>10) warmResets++;
  always @(negedge clk) if(stage===41 && !dut.rcc_running[7]) begin
    if(frozenCycles==0) frozenValue=dut.atim.core_cnt;
    if(frozenCycles!=0 && dut.atim.core_cnt!==frozenValue) $fatal(1,"ATIM advanced while gated");
    frozenCycles++;
  end
  always @(posedge dut.rcc_clocks[7]) if(stage===41 && !dut.rcc_running[7]) $fatal(1,"gated ATIM edge");
  reg [3:0] seen=0, claimed=0;
  bit gotSip, gotTip, claimRead;
`ifdef SECOND_MASTER
  assign board=gpio;
`else
  `include "board.svh"
  assign board={sdaBus,sclBus,gpio[13:11],oe[10] ? pads[10] : 1'b1,gpio[9:0]};
`endif
  // Track instruction reads separately from CPU loads and DMA reads of the same ROM.
  bit ifStalled, ifPending, discard, wordReady;
  bit [4095:0] seenPC;
  reg [31:0] ifPC, wordPC;
  integer ifStart, minWait=120000, maxWait=0, ifReads=0, refetches=0, drops=0;
  task automatic checkFetch;
    begin
      if(dut.cpu.core.fd_valid && dut.cpu.core.df_ready && !dut.cpu.core.err_refresh) begin
        if(!wordReady || dut.cpu.core.fd_pc!==wordPC || dut.cpu.core.fd_inst!==rom[wordPC[13:2]])
          $fatal(1,"decode without matching AXI instruction at %h",dut.cpu.core.fd_pc);
        wordReady=0;
      end
      // A redirect may occur while the old AR is stalled, before its handshake.
      if(ifStalled && (dut.cpu.axi_arvalid!==1 || dut.cpu.axi_araddr!==ifPC))
        $fatal(1,"XIP fetch withdrawn or changed under backpressure at %h",ifPC);
      if(dut.cpu.axi_arvalid && !dut.cpu.core.arbiter.m_working) begin
        if(ifPending || dut.cpu.axi_arlen!==0 || dut.cpu.axi_arsize!==2 || dut.cpu.axi_arburst!==0 ||
           dut.cpu.axi_araddr[31:14]!==18'h08000 || dut.cpu.axi_araddr[1:0]!==0)
          $fatal(1,"invalid single-word XIP fetch at %h",dut.cpu.axi_araddr);
        ifPC=dut.cpu.axi_araddr;
        ifStalled=!dut.cpu.axi_arready;
        if(dut.cpu.axi_arready) begin ifPending=1; ifStart=cycles; ifReads++; end
      end
      if(dut.cpu.core.err_refresh) begin
        wordReady=0;
        if(ifStalled || ifPending) discard=1;
      end
      if(dut.cpu.core.af_ready && !(ifPending && dut.cpu.axi_rvalid && dut.cpu.axi_rready))
        $fatal(1,"IFU accepted an instruction without an AXI response");
      if(ifPending && dut.cpu.axi_rvalid && dut.cpu.axi_rready) begin
        if(dut.cpu.axi_rlast!==1 || dut.cpu.axi_rid!==0 || dut.cpu.axi_rresp!==0 ||
           dut.cpu.axi_rdata!==rom[ifPC[13:2]] || dut.cpu.core.af_ready!==(!discard))
          $fatal(1,"bad XIP response at %h data=%h discard=%b ready=%b",
            ifPC,dut.cpu.axi_rdata,discard,dut.cpu.core.af_ready);
        if(cycles-ifStart<minWait) minWait=cycles-ifStart;
        if(cycles-ifStart>maxWait) maxWait=cycles-ifStart;
        if(discard) drops++;
        else begin
          if(seenPC[ifPC[13:2]]) refetches++;
          seenPC[ifPC[13:2]]=1;
          wordPC=ifPC; wordReady=1;
        end
        ifPending=0; discard=0;
      end
    end
  endtask
  always @(posedge clk) if(resetn) begin
    cycles++;
    if(cycles>190000) $fatal(1,"timeout stage=%h fetch=%0d PC request=%h irq=%b",stage,fetches,dut.cpu_axi_araddr,dut.cpu.plic_eip);
    if((dut.cpu.axi_arvalid && dut.cpu.axi_arid!==0) || (dut.cpu.axi_awvalid && dut.cpu.axi_awid!==0))
      $fatal(1,"CPU no longer uses fixed AXI ID 0");
    if(!dut.cpu.reset) checkFetch();
    else begin ifPending=0; ifStalled=0; discard=0; wordReady=0; end
    if(dut.cpu.clint_sip) gotSip=1;
    if(dut.cpu.clint_tip) gotTip=1;
    if(dut.cpu.reset) claimRead=0;
    else begin
      if(dut.cpu.axi_arvalid && dut.cpu.axi_arready && dut.cpu.axi_araddr==32'he1200004) claimRead=1;
      if(claimRead && dut.cpu.axi_rvalid && dut.cpu.axi_rready) begin
        if(dut.cpu.axi_rdata>=6 && dut.cpu.axi_rdata<=9) claimed[dut.cpu.axi_rdata-6]=1;
        claimRead=0;
      end
    end
    seen<=seen|{dut.atim_irqBreak,dut.atim_irqTriggerCom,dut.atim_irqCC,dut.atim_irqUpdate};
    if((pads[2:0]&pads[6:4]&oe[2:0]&oe[6:4])!==0) $fatal(1,"shoot-through at GPIO");
    if(stage===4 && !checkedPWM) begin
      if(pads[0] && !previous) begin
        if(lastRise!=0) begin
          if(cycles-lastRise!=32 || highs!=9 || lows!=17) $fatal(1,"PWM period=%d high=%d comp=%d",cycles-lastRise,highs,lows);
          checkedPWM=1;
        end
        lastRise=cycles; highs=0; lows=0;
      end
      highs+=pads[0]; lows+=pads[4];
    end
    previous=pads[0];
  end
`ifndef SECOND_MASTER
  bit [31:1] realSources;
  integer periodicG=0,periodicA=0,periodicD=0;
  always @(posedge clk) begin
    if(dut.rcc_systemResetn===1) begin
      for(integer source=1;source<=31;source++) if(dut.irq_sources[source]===1) realSources[source]=1;
    end
    if(stage===55) begin
      if(dut.gtim_trgo) periodicG++;
      if(dut.atim_trgo) periodicA++;
      if(dut.matrix_events[3]) periodicD++;
    end
  end
  initial begin
    wait(stage===56);
    if(periodicD<32 || periodicA!=periodicD || periodicG/2!=periodicA)
      $fatal(1,"cascade counts %d %d %d",periodicG,periodicA,periodicD);
    $display("PASS periodic GTIM %0d -> ATIM %0d -> Event 21 %0d, 32 DMA words",periodicG,periodicA,periodicD);
  end
`endif
  always @(stage) begin
    if(stage==='1) $fatal(1,"firmware failure got=%h expected=%h",dut.fabric.sram0.ram.mem[2],dut.fabric.sram0.ram.mem[3]);
    if(stage>0 && stage<=19) $display("stage %0d cycle %0d",stage,cycles);
  end
  initial begin
    // Assert an explicit reset edge before the first clock so registered SRAM pins are known.
    resetn=1; #1 resetn=0;
    repeat(6) @(negedge clk); resetn=1;
    wait(stage===1);
    if(frozenCycles<8) $fatal(1,"ATIM gate test not reached");
`ifndef SECOND_MASTER
    if(warmResets!=3 || watchdogResets!=2 || !stalledReset || !earlyReset) $fatal(1,"reset count=%d",warmResets);
    $display("PASS WWDG DMA rejection, IRQ refresh, stalled %s timeout, early reset and recovery",$test$plusargs("stallB")?"write":"read");
`endif
    $display("PASS RCC boot, clock gate, MMIO wake, isolated reset, warm resets=%0d",warmResets);
    if(oe!==0 || dut.uartCtrl_dio_rx_i!==1) $fatal(1,"reset GPIO and UART idle");
    wait(stage===10);
    if({oe[10],pads[10]}!==2'b11 || dut.uartCtrl_dio_rx_i!==0) $fatal(1,"UART routes");
    gpio[11]=1; gpio[12]=1; #1;
    if(dut.uartCtrl_dio_rx_i!==1 || dut.gtim_dio_i[0]!==1) $fatal(1,"legacy RX/GTIM routes");
    wait(stage===2); if({oe[6:0],pads[6:0]}!=={7'h7f,7'h0f}) $fatal(1,"main routes");
    if({oe[11:10],pads[11:10]}!==0) $fatal(1,"legacy/0xff disconnect selected an active output");
    wait(stage===3); if({oe[6:0],pads[6:0]}!=={7'h7f,7'h70}) $fatal(1,"complement routes");
    wait(stage===5); if(!checkedPWM) $fatal(1,"PWM missing");
    @(negedge clk); stopClock=1; #2 gpio[8]=1; #2;
    if({oe[6:0],pads[6:0]}!==0) $fatal(1,"BKIN async shutdown");
    #24 gpio[8]=0; #12; if(oe[6:0]!==0) $fatal(1,"BKIN not latched");
    stopClock=0;
    wait(stage===6); if(pads[6:0]!==15) $fatal(1,"manual recovery");
    wait(stage===43); if({oe[6:0],pads[6:0]}!==0) $fatal(1,"ATIM reset did not release pads");
    wait(stage===7); repeat(5) begin repeat(4) @(negedge clk); gpio[7]=1; repeat(4) @(negedge clk); gpio[7]=0; end
    wait(stage===8); repeat(4) @(negedge clk); gpio[9]=1;
    for(mode=0;mode<5;mode++) checkCascade(20+mode);
    for(mode=0;mode<5;mode++) checkCascade(30+mode);
    wait(stage===9);
    if(seen!==15 || claimed!==15 || !gotSip || !gotTip || fetches==0 ||
       {dut.cpu.plic_eip,dut.cpu.clint_tip,dut.cpu.clint_sip}!==0)
      $fatal(1,"IRQ coverage=%h claims=%h sip=%b tip=%b",seen,claimed,gotSip,gotTip);
    if(deadlines!=4) $fatal(1,"expected four CLINT deadlines, got %0d",deadlines);
    $display("PASS CLINT MSIP/MTIP x4 at 12 us, PLIC ATIM claim/complete IDs 6..9");
    if(!refetches || !drops) $fatal(1,"missing repeated fetch or in-flight flush");
    $display("PASS uncached XIP: AR=%0d repeated=%0d discarded=%0d AR-to-R=%0d..%0d cycles",
      ifReads,refetches,drops,minWait,maxWait);
`ifndef SECOND_MASTER
    if(dut.fabric.sram0.ram.mem[1]!==6 || !i2cDone || completions!=64 || !faultsChecked)
      $fatal(1,"DMA test incomplete");
    if(realSources!==31'h7fffffff || periodicD<32) $fatal(1,"missing IRQ sources %h or cascade",~realSources);
    $display("PASS PLIC IDs 1..31 including groups, EXTI and SysTick, nested GTIM/UART, eight DMA claims");
    $display("PASS HW DMA: SRAM, UART, SPI, I2C, ATIM DMAR, GTIM, XIP and CPU interrupt");
`endif
    $display("PASS Soc Darch XIP AXI ATIM GPIO BKIN ITR IRQ half=%0.2f cycles=%0d",halfPeriod,cycles);
`ifdef SECOND_MASTER
    verify_memory();
`endif
    $finish;
  end
  initial #4000000 $fatal(1,"wall-clock timeout");
endmodule
