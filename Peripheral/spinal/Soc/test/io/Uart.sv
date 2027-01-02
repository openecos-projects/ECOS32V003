`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  bit rx=1,cts=0;
  wire tx,te,rts,re,ck,ce,irq,dr,dt,busy;
  wire line=te?tx:1'b1;
  AxiLite4Uart dut(`AXI,.dio_tx_o(tx),.dio_tx_oen(te),.dio_rx_i(rx),.dio_tx_i(line),
    .dio_cts_i(cts),.dio_ck_i(1'b0),.dio_rts_i(1'b0),.dio_rts_o(rts),.dio_rts_oen(re),
    .dio_ck_o(ck),.dio_ck_oen(ce),.irq(irq),.dmaRx(dr),.dmaTx(dt),.clockBusy(busy));
  integer clocks=0;
  always @(posedge ck) if(ce) clocks++;
  task automatic send(input integer data,bits,parity,stops,input bit bad=0,glitch=0,stopbad=0);
    bit p;
    p=parity==2;
    rx=0;repeat(16) tick();
    for(integer i=0;i<bits;i++) begin
      rx=data[i];p=p^rx;
      repeat(8) tick();if(glitch && i==2) rx=!rx;tick();rx=data[i];repeat(7) tick();
    end
    if(parity) begin rx=p^bad; repeat(16) tick(); end
    rx=!stopbad;repeat(16*stops) tick();rx=1;repeat(6) tick();
  endtask
  task automatic verifyTx(input integer data,bits,parity,stops);
    bit p;
    p=parity==2;
    @(negedge line);repeat(8) tick();eq(line,0,"start");
    for(integer i=0;i<bits;i++) begin repeat(16) tick();eq(line,data[i],"data bit");p=p^data[i];end
    if(parity) begin repeat(16) tick();eq(line,p,"parity");end
    repeat(stops) begin repeat(16) tick();eq(line,1,"stop");end
    repeat(10) tick();
  endtask
  integer fmt,data,i,j,k;
  initial begin
    reset();put(0,15);get(20,0);get(24,0);
    for(i=7;i<=9;i++) for(j=0;j<=2;j++) for(k=1;k<=2;k++) begin
      fmt=(i==7?1:i==9?2:0)|(j==0?0:j==1?4:12)|((k-1)<<4)|32|512;
      data='h1a5&((1<<i)-1);put(20,fmt);get(20,fmt);clocks=0;
      fork put(4,data);verifyTx(data,i,j,k);send(data,i,j,k);join
      eq(clocks,i,"CK pulses");eq(dr,1,"RX ready");get(4,data);eq(dr,0,"pop");
    end
    put(20,36);put(12,64);send(3,8,1,1,1);eq(irq,1,"parity IRQ");eq(dr,0,"discard bad");put(16,4);eq(irq,0,"clear");
    send(3,8,1,1,0,1); get(4,3);read(16,value);eq(value[7],1,"noise");put(16,128);
    send(3,8,1,1,0,0,1);read(16,value);eq(value[4],1,"framing");put(16,4);
    put(20,192);cts=1;repeat(5) tick();put(4,85);repeat(20) begin tick();eq(tx,1,"CTS block");end
    fork begin cts=0;end verifyTx(85,8,0,1);join
    put(28,'h0202);put(12,1);send(1,8,0,1);eq(irq,0,"below watermark");
    for(i=2;i<=9;i++) send(i,8,0,1);
    eq({re,rts,irq},7,"RTS and IRQ");read(16,value);eq(value[5],1,"overrun");
    for(i=1;i<=8;i++) get(4,i);
    eq(rts,0,"RTS resume");put(20,256);fork put(4,85);verifyTx(85,8,0,1);join
    eq({te,dr},0,"half duplex release and no echo");
    reset();put(0,15);put(20,1024);rx=0;
    fork
      put(4,'ha5);
      begin
        for(integer b=0;b<8;b++) begin
          rx=(8'hc3>>b)&1;
          @(posedge ck); #1;eq(line,(8'ha5>>b)&1,"sync TX");@(negedge ck);
        end
      end
    join
    rx=1;repeat(35) tick();get(4,'hc3);
    reset(); put(0,15);put(24,128);get(24,128);
    fork put(4,85);begin @(negedge tx); repeat(16) tick();eq(tx,1,"fraction short");repeat(16) tick();eq(tx,1,"fraction long");tick();eq(tx,0,"fraction edge");end join
    reset();put(0,15);put(20,2048);put(12,1024);
    fork
      put(32,1);
      begin @(negedge tx);repeat(207) begin tick();eq(tx,0,"break");end tick();eq(tx,1,"delimiter");end
    join
    rx=0; repeat(185) tick();rx=1;repeat(6) tick();eq(irq,1,"break IRQ");put(16,1024);eq(irq,0,"break clear");
    // Independent 8N1 peer, baud mismatch in both directions, fractional divider.
    reset();put(0,15);put(24,128);put(20,32);
    for(integer delta=-2;delta<=2;delta+=4) begin
      for(integer b=0;b<10;b++) begin
        rx=(10'h34a>>b)&1; #(16500.0*(100+delta)/(100*`MHZ));
      end
      repeat(8) tick();get(4,'ha5);
    end
    put(20,3);get(20,32);put(20,'h500);get(20,32);
    cts=1;put(20,64);repeat(4) tick();
    for(i=0;i<9;i++) put(4,i);
    read(8,value);eq({value[15],value[12],dt},6,"TX full and overflow");
    put(16,256);read(8,value);eq(value[15],0,"clear TX overflow");
    $display("PASS UART checks=%0d",checks);$finish;
  end
endmodule
