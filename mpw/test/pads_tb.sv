`timescale 1ns/1ps
// Exercise every physical bidirectional model, including a board pull-up.
module pads_tb;
  wire [45:0] pins, din;
  reg [45:0] data, oe, external_data, external_oe;
  bit pull;
  PadRing ring(.pins(pins),.dout(data),.oe(oe),.din(din));
  for(genvar p=0;p<46;p++) begin : board
    assign pins[p] = external_oe[p] ? external_data[p] : 1'bz;
    assign (pull1,pull0) pins[p] = pull ? 1'b1 : 1'bz;
  end
  integer checks=0;
  initial begin
    external_oe=0; data=0; oe=0; #2;
    if(pins!==46'bz) $fatal(1,"release");
    for(integer n=0;n<46;n++) begin
      data=46'b1<<n;oe='1;#2;
      if(pins!==data || din!==data) $fatal(1,"out %d",n);
      oe=0;external_data=~data;external_oe='1;#2;
      if(din!==external_data) $fatal(1,"input %d",n);
      external_oe=0;pull=1;oe=data;data=0;#2;
      if(din!==~oe) $fatal(1,"open drain low %d",n);
      oe=0;#2;if(din!=='1) $fatal(1,"open drain release %d",n);
      external_oe=46'b1<<n;external_data=0;#2;
      if(din!==~external_oe) $fatal(1,"peer %d",n);
      data='1;oe=external_oe;#2;
      if(pins[n]!==1'bx) $fatal(1,"collision %d",n);
      external_oe=0;oe=0;pull=0;#2;
      if(pins!==46'bz) $fatal(1,"high-Z %d",n);
      checks+=7;
    end
    $display("PASS CDG PDBSDU signals=46 checks=%0d input/output/OE, open drain, contention",checks);
    $finish;
  end
endmodule
