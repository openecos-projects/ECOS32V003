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
  faultsChecked=1;
  $display("PASS SPI pair abort + restart and ATIM overcapture abort");
end
integer firstRead=0, completions=0;
always @(posedge clk) if(stage===16) begin
  if(dut.dma.mem_ar_valid && dut.dma.mem_ar_ready && !firstRead) firstRead=cycles;
  if(dut.dma.mem_b_valid && dut.dma.mem_b_ready) begin
    completions++;
    if(completions==64) $display("M2M first AR to last B inclusive: %0d clocks for 256 bytes",cycles-firstRead+1);
  end
end
