`timescale 1ns/1ps
module watchdog_soc_tb;
  bit clk,resetn,lsi,stopped;
  always #5 if(!stopped) clk=!clk;
  initial begin #163; forever #12500 lsi=!lsi;end
  wire [39:0] oe,pads;
  wire [3:0] dq,drive;
  wire cs,sck;
  reg [3:0] di;
`ifdef EXTERNAL
  SocWithLsi dut(.lsi(lsi),
`else
  Soc dut(
`endif
    .clk(clk),.resetn(resetn),.boot0(1'b0),.tamper(1'b0),.gpio_i(40'b0),.gpio_o(pads),.gpio_oen(oe),
    .flash_dio_i(di),.flash_dio_o(dq),.flash_dio_oen(drive),.flash_csn_o(cs),.flash_sck_o(sck),
    .flash_csn_i(1'b1),.flash_sck_i(1'b0));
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
  always @(stage) if(stage==='1) $fatal(1,"watchdog firmware failure");
  time haltAt;
  initial begin
    $readmemh("watchdog.hex",image);resetn=1;#1 resetn=0;repeat(8) @(negedge clk);resetn=1;
    wait(stage===71);@(negedge clk);
    if({oe[16],pads[16]}!==3) $fatal(1,"missing active pin");
    haltAt=$time;stopped=1;
`ifdef EXTERNAL
    @(negedge dut.rcc_systemResetn);#1;
    if(!dut.iwdg_trip || oe!==0 || $time-haltAt<190000 || $time-haltAt>205000) $fatal(1,"LSI shutdown");
    repeat(3) @(posedge lsi);#1;
    if(dut.iwdg_trip || dut.rcc_systemResetn!==0) $fatal(1,"premature restart");
    stopped=0;
`else
    #250000;
    if(!dut.rcc_systemResetn || oe[16]!==1) $fatal(1,"same-clock timer advanced");
    stopped=0;@(negedge dut.rcc_systemResetn);#1;
    if(!dut.iwdg_trip || oe!==0) $fatal(1,"fallback shutdown");
`endif
    wait(stage===72);
    $display("PASS IWDG CPU DMA denied, feed, stop clock, cause bit 4, reset and XIP restart");$finish;
  end
  initial #1500000 $fatal(1,"watchdog timeout stage=%h",stage);
endmodule
