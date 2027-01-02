`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  bit si,ss=1,mo,mi,abortDma;
  wire sck,cs,mosi,mosiOe,miso,oe,irq,dr,dt,busy;
  wire [2:0] extra;
  AxiLite4Spi dut(`AXI,.spi_sck_o(sck),.spi_sck_i(si),.spi_csn_o(cs),.spi_csn_i(ss),
    .spi_mosi_o(mosi),.spi_mosi_oen(mosiOe),.spi_mosi_i(mo),.spi_miso_o(miso),.spi_miso_i(mi),.spi_miso_oen(oe),
    .spi_extraCs_o(extra),.spi_extraCs_i(3'b111),.dmaAbort(abortDma),.dmaRx(dr),.dmaTx(dt),.irq(irq),.clockBusy(busy));
  integer mode,rev,width,idx,i,frms=0;
  integer halfCycles,offsetNs;
  task automatic halfSck;
    #(1000.0*halfCycles/`MHZ);
  endtask
  reg [31:0] txword,rxword;
  always @(negedge cs) frms++;
  task automatic master_peer;
    wait(!cs);repeat(3) begin tick();eq(sck,mode[1],"setup");end
    for(integer b=0;b<width;b++) begin
      idx=rev?b:width-1-b;
      if(!mode[0]) mi=rxword[idx];
      wait(sck!=mode[1]);#1;
      if(mode[0]) mi=rxword[idx];
      eq(mosi,txword[idx],"master data");
      wait(sck==mode[1]);#1;
    end
    repeat(3) begin tick();eq(cs,0,"CS hold");end
    wait(cs);#1;
  endtask
  task automatic slave_peer;
    ss=0;repeat(7) tick();#(offsetNs);eq(oe,1,"MISO enabled");
    for(integer b=0;b<width;b++) begin
      idx=rev?b:width-1-b;
      if(!mode[0]) mo=rxword[idx];
      if(!mode[0]) eq(miso,txword[idx],"slave CPHA0");
      si=!mode[1];if(mode[0]) mo=rxword[idx];halfSck();
      if(mode[0]) eq(miso,txword[idx],"slave CPHA1");
      si=mode[1];halfSck();
    end
    ss=1;#1;eq(oe,0,"async release");repeat(6) tick();
  endtask
  initial begin
    if(!$value$plusargs("halfCycles=%d",halfCycles)) halfCycles=6;
    if(!$value$plusargs("offsetNs=%d",offsetNs)) offsetNs=0;
    reset();put(4,3);put(16,'h0404);
    for(mode=0;mode<4;mode++) for(rev=0;rev<2;rev++) begin
      for(i=0;i<4;i++) begin
        width=i==0?1:i==1?8:i==2?13:32;
        txword='h91375a3b & (32'hffffffff>>(32-width));rxword='h72ad8625 & (32'hffffffff>>(32-width));
        si=mode[1];put(0,(width<<8)|(mode<<3)|(rev<<5)|64);
        fork put(8,txword); master_peer();join
        eq(dr,1,"master RX");get(8,rxword);eq(dr,0,"master pop");
        put(0,(width<<8)|(mode<<3)|(rev<<5)|4);put(8,txword);slave_peer();eq(dr,1,"slave RX");get(8,rxword);
      end
    end
    put(0,4);si=0;repeat(6) tick();ss=0;repeat(7) tick();si=1;repeat(6) tick();
    ss=1;repeat(6) tick();si=0;read(12,value);eq(value[4],1,"slave short frame");put(12,16);
    put(32,12);ss=0;repeat(20) tick();ss=1;repeat(6) tick();read(12,value);eq(value[6],1,"slave timeout");
    put(0,0);put(4,7);put(0,'h400c2);frms=0;
    for(i=0;i<4;i++) put(8,8'h71+i);
    while(busy) tick(); tick();eq(frms,1,"continuous CS");get(28,'h44);
    for(i=0;i<4;i++) get(8,8'h71+i);
    for(i=0;i<4;i++) begin
      put(0,1|(i<<16));eq({extra,cs},15^(1<<i),"one hot active low select");
    end
    put(0,'h400c2);for(i=0;i<6;i++) put(8,8'h31+i);
    while(busy) tick();read(12,value);eq(value[5],1,"RX overflow");
    for(i=0;i<4;i++) get(8,8'h31+i);
    put(12,32);read(12,value);eq(value[5],0,"overflow cleared");
    put(0,'h400c2);put(8,51);put(8,52);abortDma=1;tick();abortDma=0;wait(!busy);repeat(5) tick();eq(dr,0,"abort flush");
    reset();put(0,'h200003);put(36,1);
    for(i=1;i<=9;i++) begin put(8,48+i);while(busy) tick();end
    get(36,32'h29b129b1);
    put(0,'h80001);eq(mosiOe,0,"3-wire release");mo=1;put(8,0);while(busy) tick();get(8,255);
    put(0,'h180001);eq(mosiOe,1,"3-wire drive");put(8,123);while(busy) tick();eq(dr,0,"no echo");
    $display("PASS SPI checks=%0d",checks);$finish;
  end
endmodule
