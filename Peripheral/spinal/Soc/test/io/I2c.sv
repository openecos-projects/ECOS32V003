`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  bit holdScl,pullSda;
  wire sclLow,sdaLow,irq,dr,dt,busy,sclOut,sdaOut;
  wire scl=!(sclLow || holdScl), sda=!(sdaLow || pullSda);
  AxiLite4I2c dut(`AXI,.i2c_scl_i(scl),.i2c_sda_i(sda),.i2c_scl_o(sclOut),.i2c_sda_o(sdaOut),
                 .i2c_scl_oen(sclLow),.i2c_sda_oen(sdaLow),.irq(irq),.dmaRx(dr),.dmaTx(dt),.clockBusy(busy));
  integer cycles=0, starts=0, stops=0, edges=0, div, oldEdge, highCycles, lowCycles;
  always @(posedge clk) begin cycles++;if(resetn && {sclOut,sdaOut}!==0) $fatal(1,"push-pull");end
  always @(negedge sda) if(scl) starts++;
  always @(posedge sda) if(scl) stops++;
  always @(posedge scl) edges++;
  task automatic done;
    do read(16,value); while(value[0]);
  endtask
  task automatic cmd(input integer code);put(12,code);done();endtask
  task automatic peer_rx(input [7:0] data,input bit ack=1);
    for(integer i=7;i>=0;i--) begin
      @(posedge scl); #1;eq(sda,data[i],"SDA TX");
      if(i!=7) eq(cycles-oldEdge,highCycles+lowCycles,"SCL period"); oldEdge=cycles;
      @(negedge scl); #1;eq(cycles-oldEdge,highCycles,"SCL high");
    end
    #2;pullSda=ack;@(posedge scl);@(negedge scl);#2;pullSda=0;
  endtask
  task automatic peer_tx(input [7:0] data,input bit nack);
    for(integer i=7;i>=0;i--) begin
      #2;pullSda=!data[i];@(posedge scl);@(negedge scl);
    end
    #2;pullSda=0;@(posedge scl);#1;eq(sda,nack,"master ACK/NACK");@(negedge scl);
  endtask
  task automatic ext_start;
    pullSda=0;repeat(10) tick();holdScl=0;repeat(10) tick();pullSda=1;repeat(10) tick();holdScl=1;repeat(10) tick();
  endtask
  task automatic ext_write(input [7:0] data,input bit nack);
    for(integer k=7;k>=0;k--) begin
      pullSda=!data[k];repeat(10) tick();holdScl=0;repeat(10) tick();holdScl=1;repeat(10) tick();
    end
    pullSda=0;repeat(10) tick();holdScl=0;repeat(10) tick();eq(sda,nack,"10-bit ACK");holdScl=1;repeat(10) tick();
  endtask
  integer prev_edges;
  initial begin
    reset();put(0,41);
    for(integer speed=1;speed<=4;speed=speed*4) begin
      put(0,speed==1 ? 105 : 41);
      div=speed==1 ? (`MHZ*10/4)-1 : (`MHZ*10+11)/12-1;
      lowCycles=2*(div+1);highCycles=(speed==1 ? 2 : 1)*(div+1);
      if(highCycles*1000 < `MHZ*(speed==1 ? 4000 : 600) || lowCycles*1000 < `MHZ*(speed==1 ? 4700 : 1300)) $fatal(1,"I2C timing");
      put(4,div);
      put(44,1); starts=0;stops=0;cmd(1);put(8,'ha0);fork cmd(2);peer_rx('ha0);join
      put(40,2);
      fork
        begin wait(dt);put(8,'h36);wait(dt);put(8,'hca);done();end
        begin peer_rx('h36);peer_rx('hca);end
      join
      cmd(1);put(8,'ha1);fork cmd(2);peer_rx('ha1);join
      fork
        begin put(40,'h30002);wait(dr);get(20,'hc5);wait(dr);get(20,'h6a);done();end
        begin peer_tx('hc5,0);peer_tx('h6a,1);end
      join
      eq(starts,2,"repeated start");eq(stops,1,"auto stop");eq(value[2],0,"transaction error");
      get(44,'h62);
      $display("I2C clock=%0d MHz DIV=%0d high=%0d low=%0d cycles",`MHZ,div,highCycles,lowCycles);
    end
    cmd(1);put(8,'ha0);fork cmd(2);peer_rx('ha0,0);join eq(value[3],1,"NACK");cmd(16);put(16,4);
    put(28,1<<16);cmd(1);put(8,255);pullSda=1;cmd(2);eq({irq,sclLow,sdaLow},4,"arbitration release");
    put(16,1<<16);eq(irq,0,"arbitration clear");prev_edges=edges;cmd(32);
    eq(edges-prev_edges,10,"nine pulses and STOP");eq(value[17],1,"stuck SDA");
    pullSda=0;put(16,4);cmd(32);eq(value[2],0,"recovery");
    holdScl=1;cmd(1);eq(value[4],1,"SCL timeout");holdScl=0;put(16,4);
    cmd(3);eq(value[18],1,"invalid command");put(16,4);
    cmd(1);put(40,1);done();eq(value[4],1,"service timeout");eq({sclLow,sdaLow},0,"timeout stop");
    put(0,13);repeat(8) tick();pullSda=1;tick();pullSda=0;repeat(8) tick();read(16,value);eq(value[9],0,"reject glitch");
    put(0,0);put(36,'h554);put(0,29);
    ext_start();ext_write('hf5,1); // no 10-bit read without matching write header
    ext_start();ext_write('hf4,0);ext_write('hab,1);
    ext_start();ext_write('hf4,0);ext_write('haa,0);ext_write('h31,0);get(20,'h31);
    put(8,'ha7);ext_start();ext_write('hf5,0);
    value=0;
    repeat(8) begin holdScl=0;repeat(10) tick();value={value[30:0],sda};holdScl=1;repeat(10) tick();end
    eq(value,'ha7,"10-bit target read");
    holdScl=0;repeat(10) tick();holdScl=1;repeat(10) tick();
    pullSda=1;repeat(10) tick();holdScl=0;repeat(10) tick();pullSda=0;repeat(10) tick();
    read(16,value);eq(value[9],0,"10-bit STOP");
    put(0,0);put(36,'h65);put(0,5);
    ext_start();ext_write('h65,0);holdScl=0;repeat(4100) tick();
    read(16,value);eq(value[4],1,"target stretch timeout");eq({sclLow,sdaLow},0,"target release");
    $display("PASS I2C checks=%0d",checks);$finish;
  end
endmodule
