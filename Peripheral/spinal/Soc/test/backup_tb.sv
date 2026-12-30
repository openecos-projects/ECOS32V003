`timescale 1ns/1ps
// Simulated flash and real Darch firmware. POR is distinct from SYSRESET.
module backup_tb;
  bit clk,resetn,lsi,stopped,tamper;
  always #(500.0/`MHZ) if(!stopped) clk=!clk;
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
    .clk(clk),.resetn(resetn),.boot0(1'b0),.tamper(tamper),.gpio_i(40'b0),.gpio_o(pads),.gpio_oen(oe),
    .flash_dio_i(di),.flash_dio_o(dq),.flash_dio_oen(drive),.flash_csn_o(cs),.flash_sck_o(sck),
    .flash_csn_i(1'b1),.flash_sck_i(1'b0));
  reg [7:0] image[0:4095];
  reg [23:0] address;
  integer quads=0,serialN=0,dataN=0;
  always @(posedge cs or posedge sck) begin
    if(cs) begin quads=0;serialN=0;dataN=0;address=0;end
    else if(drive==15) begin if(quads<6) address={address[19:0],dq};quads++;end
    else if(quads==8) dataN++;
    else serialN++;
  end
  always @* begin
    di=serialN==15 ? 4'hf : 4'hd;
    if(!cs && quads==8 && dataN>4) di=image[(address+(dataN-5)/2)&4095]>>(dataN[0]?4:0);
  end
  wire [31:0] stage=dut.fabric.sram0.ram.mem[0];
  integer seconds=0,warm=0;
  bit alarmSeen,blocked;
  always @(posedge dut.rtc_second) if(stopped) seconds++;
  always @(negedge dut.rcc_systemResetn) if(resetn) warm++;
  always @(negedge clk) if(resetn) begin
    if(stage==='1) $fatal(1,"backup failure got=%h expected=%h",dut.fabric.sram0.ram.mem[2],dut.fabric.sram0.ram.mem[3]);
    if(dut.pwr_sleepGrant || dut.pwr_stopGrant || dut.pwr_standbyGrant) $fatal(1,"unsafe grant");
    if(dut.rtc_alarm && oe[39] && pads[39]) alarmSeen=1;
    if(dut.bkp_tamperFlag && !oe[39]) blocked=1;
  end
  initial begin
    $readmemh("backup.hex",image);resetn=1;#1 resetn=0;repeat(8) @(negedge clk);resetn=1;
    wait(stage===81);@(negedge clk);stopped=1;
    #800000;
`ifdef EXTERNAL
    if(seconds!=4) $fatal(1,"external RTC pulses=%d",seconds);
`else
    if(seconds!=0) $fatal(1,"MPC RTC ran without slot clock");
`endif
    stopped=0;
    wait(stage===82);@(negedge clk);tamper=1;repeat(8) @(negedge clk);tamper=0;
    wait(stage===83);if(!alarmSeen || !blocked || warm!=1 || oe[39]!==0) $fatal(1,"missing alarm, trip or reset");
    $display("PASS %0d MHz retained RTC/BKP, DBP, DMA denial, alarm pin, PLIC28, TAMPER, BDRST, stopped-clock pulses=%0d",`MHZ,seconds);$finish;
  end
  initial #4500000 $fatal(1,"backup timeout stage=%h fetch=%h",stage,address);
endmodule
