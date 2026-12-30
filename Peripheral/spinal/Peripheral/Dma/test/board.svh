// External I2C master, with wired-AND pad feedback and support for slave clock stretching.
bit sclLow,sdaLow,i2cDone;
wire sclBus=!(sclLow || oe[14]);
wire sdaBus=!(sdaLow || oe[15]);
task automatic delay_bus; repeat(12) @(negedge clk); endtask
task automatic start_bus;
  delay_bus; sdaLow=1; delay_bus; sclLow=1;
endtask
task automatic stop_bus;
  sdaLow=1; delay_bus; sclLow=0; wait(sclBus); delay_bus; sdaLow=0; delay_bus;
endtask
task automatic transfer_bit(input bit driveLow,output bit sample);
  sdaLow=driveLow; delay_bus; sclLow=0; wait(sclBus); delay_bus;
  sample=sdaBus; sclLow=1; delay_bus;
endtask
task automatic send_byte(input [7:0] data);
  bit sample;
  for(integer i=7;i>=0;i--) transfer_bit(!data[i],sample);
  transfer_bit(0,sample);
  if(sample!==0) $fatal(1,"I2C NACK on %h",data);
endtask
task automatic recv_byte(input [7:0] expected,input bit ack);
  bit sample;
  reg [7:0] data;
  for(integer i=7;i>=0;i--) begin transfer_bit(0,sample); data[i]=sample; end
  transfer_bit(ack,sample);
  if(data!==expected) $fatal(1,"I2C got %h expected %h",data,expected);
endtask
initial begin
  wait(stage===15);
  start_bus; send_byte(8'h64); send_byte(8'ha5); send_byte(8'h3c); stop_bus;
  start_bus; send_byte(8'h65); recv_byte(8'h78,1); recv_byte(8'h56,0); stop_bus;
  i2cDone=1;
end
// External target for the master DMA path. Clock stretching is also exercised.
task automatic target_ack(input [7:0] expected);
  reg [7:0] got;
  for(integer k=7;k>=0;k--) begin @(posedge sclBus);got[k]=sdaBus;@(negedge sclBus);end
  if(got!==expected) $fatal(1,"master sent %h expected %h",got,expected);
  #1 sdaLow=1; sclLow=1; repeat(64) @(negedge clk); sclLow=0;
  @(posedge sclBus); @(negedge sclBus); #1 sdaLow=0;
endtask
task automatic target_data(input [7:0] data,input bit last);
  for(integer k=7;k>=0;k--) begin #1 sdaLow=!data[k];@(posedge sclBus);@(negedge sclBus);end
  #1 sdaLow=0; @(posedge sclBus); if(sdaBus!==last) $fatal(1,"master ACK/NACK"); @(negedge sclBus);
endtask
initial begin
  wait(stage===54);
  for(integer pass=0;pass<2;pass++) begin
    @(negedge sdaBus); if(!sclBus) $fatal(1,"missing START"); @(negedge sclBus);
    if(!i2cDone) $fatal(1,"slave to master switch");
    if(pass==1) begin
      target_ack(8'ha1);target_data(8'hc3,0);target_data(8'h69,1);
    end else begin
      target_ack(8'ha0);target_ack(8'h78);target_ack(8'h56);
    end
  end
  @(posedge sdaBus); if(!sclBus) $fatal(1,"missing STOP");
  $display("PASS I2C external peer: master DMA write/repeated START/read/STOP with stretch");
end
bit faultsChecked;
integer frames=0, captures=0;
always @(posedge clk) begin
  if(stage===17 && dut.dma.mem_aw_valid && dut.dma.mem_aw_ready && dut.dma.mem_aw_payload_addr=='h40005008) frames++;
  if(stage===18 && dut.atim_dmaCapture[0]) captures++;
end
initial begin
  wait(stage===17); gpio[9]=0;
  wait(stage===18);
  if(frames!=6) $fatal(1,"SPI TX after RX error or failed restart: %0d",frames);
  repeat(8) @(negedge clk);
  repeat(4) begin gpio[9]=1; repeat(2) @(negedge clk); gpio[9]=0; repeat(2) @(negedge clk); end
  wait(stage===19);
  if(captures!=4) $fatal(1,"capture injection count %d",captures);
  $display("PASS SPI pair abort + restart and ATIM overcapture abort");
end
// Drive real capture edges across the AXI read snapshot. Only the early edge loses a sample.
integer gap, eventsSeen, simultaneous, overrun;
always @(posedge clk) if(stage>=44 && stage<=46) begin
  if(dut.gtim.bus_core_driver_captures[0]) begin
    eventsSeen++;
    if(dut.gtim.bus_core_taken[0]) simultaneous++;
    if(dut.gtim.bus_core_over[0]) overrun++;
  end
end
initial begin
  wait(stage===19); gpio[12]=0;
  for(gap=4;gap<=6;gap++) begin
    eventsSeen=0; simultaneous=0; overrun=0;
    wait(stage===40+gap); repeat(8) @(negedge clk);
    gpio[12]=1; repeat(2) @(negedge clk); gpio[12]=0;
    repeat(gap-2) @(negedge clk); gpio[12]=1; repeat(2) @(negedge clk); gpio[12]=0;
    wait(stage!==40+gap);
    if(eventsSeen!=2 || simultaneous!=(gap==5) || overrun!=(gap==4))
      $fatal(1,"GTIM gap=%d captures=%d simultaneous=%d overrun=%d",gap,eventsSeen,simultaneous,overrun);
  end
  wait(stage===48);
  faultsChecked=1;
  $display("PASS GTIM duplicate CCR rejection, early/same/late capture and SPI in-flight restart");
end
integer firstRead=0, completions=0;
always @(posedge clk) if(stage===16) begin
  if(dut.dma.mem_ar_valid && dut.dma.mem_ar_ready && !firstRead) firstRead=cycles;
  if(dut.dma.mem_b_valid && dut.dma.mem_b_ready) begin
    completions++;
    if(completions==64) $display("M2M first AR to last B inclusive: %0d clocks for 256 bytes",cycles-firstRead+1);
  end
end
