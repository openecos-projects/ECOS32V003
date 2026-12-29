`timescale 1ns/1ps
module isp_tb;
  bit clock, reset, boot0=1, rx=1;
  wire [108:0] io_in,io_out,io_oe;
  // No flash model. RX is GPIO1, TX is GPIO0. The clock strap is not a reset.
  assign io_in={78'b0,boot0,1'b1,27'b0,rx,1'b0};
  MacroTop dut(.*);
  localparam realtime BIT_NS=1000000000.0/115200;
  always #(500.0/`MHZ) clock=!clock;
  wire tx=io_oe[0] ? io_out[0] : 1'b1;
  localparam integer SIZE=`IMAGE_BYTES;
  reg [7:0] packet[0:SIZE+11];
  always @(posedge clock) if (!reset && dut.soc.fabric_s_0_ar_valid) $fatal(1,"ISP attempted Flash access");
  integer i;
  task automatic send(input [7:0] value);
    rx=0; #(BIT_NS);
    for(integer k=0;k<8;k++) begin rx=value[k]; #(BIT_NS); end
    rx=1; #(BIT_NS);
  endtask
  task automatic receive(input [7:0] expected);
    reg [7:0] got;
    @(negedge tx); #(BIT_NS*1.5);
    for(integer k=0;k<8;k++) begin got[k]=tx; #(BIT_NS); end
    if(got!==expected || tx!==1) $fatal(1,"UART got %h expected %h stop %b",got,expected,tx);
    $display("UART %h at %0t",got,$time);
  endtask
  task automatic header(input [31:0] length,input bit corrupt);
    for(integer j=0;j<4;j++) send(packet[j]);
    for(integer j=0;j<4;j++) send(length[8*j+:8]);
    for(integer j=8;j<12;j++) send(packet[j] ^ ((corrupt && j==8) ? 8'h01 : 8'h00));
  endtask
  task automatic transfer(input bit corrupt);
    fork
      header(SIZE,corrupt);
      receive(8'h47);
    join
    fork
      begin for(i=12;i<SIZE+12;i++) send(packet[i]); end
      receive(corrupt ? 8'h15 : 8'h06);
    join
  endtask
  initial begin
    $readmemh("packet.hex",packet);
    #1 reset=1; repeat(8) @(negedge clock); reset=0;
    receive(8'h52); boot0=0; // no live remapping
    if($test$plusargs("negative")) begin
      fork header(3,0); receive(8'h15); join
      receive(8'h52);
      fork header(20481,0); receive(8'h15); join
      receive(8'h52);
      transfer(1); receive(8'h52);
    end
    transfer(0); receive(8'h4b);
    $display("PASS UART ISP %0d MHz, no flash, BOOT0 lock, CRC, SRAM execution",`MHZ);
    $finish;
  end
  initial begin #25000000; $fatal(1,"ISP timeout"); end
endmodule
