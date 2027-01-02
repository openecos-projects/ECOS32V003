`timescale 1ns/1ps
// Independent digital peers. No analog quantization, electrode or USB line timing model.
module frontends_tb;
  bit clk,resetn;
  always #(500.0/`MHZ) clk=!clk;
  wire [3:0] dq,drive,ach,tch;
  wire cs,sck,adcGo,touchGo,tx;
  wire [7:0] byteOut,adcTag,touchTag;
  bit [7:0] adcReply,touchReply;
  bit [7:0] byteIn;
  bit adcValid,touchValid,rx;
  bit [11:0] adcSample;
  bit [15:0] touchSample;
  reg [3:0] di;
  SocWithFrontends dut(.clk(clk),.resetn(resetn),.boot0(1'b0),.tamper(1'b0),.gpio_i(40'b0),
    .flash_dio_i(di),.flash_dio_o(dq),.flash_dio_oen(drive),.flash_csn_o(cs),.flash_sck_o(sck),
    .flash_csn_i(1'b1),.flash_sck_i(1'b0),.afe_adcStart(adcGo),.afe_adcChannel(ach),
    .afe_adcTag(adcTag),.afe_adcResponseTag(adcReply),.afe_touchTag(touchTag),.afe_touchResponseTag(touchReply),
    .afe_adcValid(adcValid),.afe_adcSample(adcSample),.afe_touchStart(touchGo),.afe_touchChannel(tch),
    .afe_touchValid(touchValid),.afe_touchSample(touchSample),.afe_txValid(tx),.afe_txData(byteOut),
    .afe_txReady(1'b1),.afe_rxActive(rx),.afe_rxValid(rx),.afe_rxData(byteIn),.afe_rxError(1'b0),.afe_busReset(1'b0));
  reg [7:0] image[0:4095];
  reg [23:0] address;
  integer quads=0,serialN=0,dataN=0;
  always @(posedge cs or posedge sck) begin
    if(cs) begin quads=0;serialN=0;dataN=0;address=0;end
    else if(drive==15) begin address={address[19:0],dq};quads++;end
    else if(quads==8) dataN++;
    else serialN++;
  end
  always @* begin
    di=serialN==15 ? 4'hf : 4'hd;
    if(!cs && quads==8 && dataN>4) di=image[(address[23:8]+(dataN-5)/2)&4095]>>(dataN[0]?4:0);
  end
  wire [31:0] stage=dut.fabric.sram0.ram.mem[0];
  integer adcCount=0,touchCount=0;
  bit usbDone;
  integer resets=0;
  bit [1:0] stalled;
  wire [2:0] released={dut.afe_usbResetn,dut.afe_touchResetn,dut.afe_adcResetn};
  reg [2:0] previous;
  always @(negedge clk) begin
    if(stage===101 && released!==previous && released!==3'b111) begin
      if(resets>=3 || released!==(3'b111 ^ (3'b001 << resets))) $fatal(1,"adapter resets %b",released);
      resets++;
    end
    previous=released;
  end
  always @(posedge clk) begin
    adcValid<=adcGo && stage!==101;touchValid<=touchGo && stage!==101;
    if(adcGo) adcReply<=adcTag;
    if(touchGo) touchReply<=touchTag;
    if(stage===101) begin
      if(adcGo && (stalled[0] || ach!==0)) $fatal(1,"extra ADC request");
      if(touchGo && (stalled[1] || tch!==0)) $fatal(1,"extra Touch request");
      stalled<=stalled | {touchGo,adcGo};
    end else if(adcGo) begin
      if(ach!==(adcCount==10 ? 6 : adcCount)) $fatal(1,"ADC sequence %d %d",adcCount,ach);
      adcCount++;adcSample<=256+ach;
    end
    if(touchGo && stage!==101) begin
      if(tch!==touchCount%10) $fatal(1,"Touch sequence");
      touchCount++;touchSample<=1000+tch+((stage==93 && (tch==0 || tch==9))?32:0);
    end
  end
  task automatic expect_packet(input integer n,input [167:0] expected);
    @(negedge clk);while(!tx) @(negedge clk);
    for(integer i=0;i<n;i++) begin
      if(!tx || byteOut!==expected[8*i+:8]) $fatal(1,"USB byte %d %h != %h",i,byteOut,expected[8*i+:8]);
      @(negedge clk);
    end
    if(tx) $fatal(1,"USB packet too long");
  endtask
  task automatic send_packet(input integer n,input [87:0] data);
    repeat(3) @(negedge clk);rx=1;
    for(integer i=0;i<n;i++) begin byteIn=data[8*i+:8];@(negedge clk);end
    rx=0;
  endtask
  initial begin
    wait(stage===95);
    expect_packet(3,`OUT_TOKEN);expect_packet(7,`HOST_DATA);send_packet(1,8'hd2);
    expect_packet(3,`IN_TOKEN);send_packet(7,`DEVICE_DATA);expect_packet(1,8'hd2);
    wait(stage===96);
    send_packet(3,`SETUP_TOKEN);send_packet(11,`SETUP_DATA);expect_packet(1,8'hd2);
    wait(stage===98);send_packet(3,`EP0_IN_TOKEN);expect_packet(21,`DESC_DATA);send_packet(1,8'hd2);
    wait(stage===99);send_packet(3,`EP0_OUT_TOKEN);send_packet(3,24'h00004b);expect_packet(1,8'hd2);
    wait(stage===101);expect_packet(3,`EP0_IN_TOKEN);
    if(stalled!==2'b11 || released!==3'b111) $fatal(1,"no concurrent requests");
    usbDone=1;
  end
  initial begin
    $readmemh("frontends.hex",image);resetn=1;#1 resetn=0;repeat(8) @(negedge clk);resetn=1;
    wait(stage===97 || stage==='1);
    if(stage==='1 || adcCount!=11 || touchCount!=50 || !usbDone)
      $fatal(1,"stage=%h got=%h expected=%h ADC=%d touch=%d USB=%b",stage,dut.fabric.sram0.ram.mem[2],dut.fabric.sram0.ram.mem[3],adcCount,touchCount,usbDone);
    if(resets!=3 || released!==3'b111) $fatal(1,"adapter reset count %d",resets);
    $display("PASS %0d MHz concurrent ADC/Touch/USB stall, busy clocks, individual adapter resets and USB timeout",`MHZ);
    $display("PASS %0d MHz ATIM->ADC10->DMA52 SRAM, injected conversion, Touch10 press/release, USB host OUT/IN and EP0 GET_DESCRIPTOR including status, IRQ28",`MHZ);$finish;
  end
  initial #1500000 $fatal(1,"frontend timeout stage=%h fetch=%h ADC=%d touch=%d",stage,address,adcCount,touchCount);
endmodule
