`timescale 1ns/1ps
// First UART character at the user-macro boundary, no internal probes or Flash model.
module ready_tb;
  bit clock,reset;
  always #5 clock=!clock;
  wire [108:0] io_in={78'b0,1'b1,1'b1,27'b0,2'b10};
  wire [108:0] io_out, io_oe;
  MacroTop dut(.*);
  wire tx=io_oe[0] ? io_out[0] : 1'b1;
  reg [7:0] value;
  initial begin
    #1 reset=1; repeat(8) @(negedge clock); reset=0;
    @(negedge tx); #13020.833;
    for(integer k=0;k<8;k++) begin value[k]=tx; #8680.556; end
    if(value!==8'h52 || tx!==1) $fatal(1,"ISP banner %h",value);
    $display("PASS BOOT0=1 UART ready at 100 MHz with no Flash model");
    $finish;
  end
  initial #160000 $fatal(1,"no banner");
endmodule
