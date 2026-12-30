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
`ifdef MPC_PINS
  wire [108:0] io_out,io_oe;
  wire [108:0] io_in={52'b0,tamper,1'b1,24'b0,3'b010,14'b0,di[3:2],6'b0,di[1:0],4'b0};
  MacroTop chip(.clock(clk),.reset(!resetn),.io_in(io_in),.io_out(io_out),.io_oe(io_oe));
  assign cs=io_out[3];assign sck=io_out[2];
  assign drive={io_oe[13:12],io_oe[5:4]};assign dq={io_out[13:12],io_out[5:4]};
  assign oe={io_oe[54:31],io_oe[27:14],io_oe[1:0]};
  assign pads={io_out[54:31],io_out[27:14],io_out[1:0]};
  always @(negedge clk) if(io_oe[56]!==0) $fatal(1,"TAMPER contention");
  `define CORE chip.soc
`else
  `define CORE dut
`ifdef EXTERNAL
  SocWithLsi dut(.lsi(lsi),
`else
  Soc dut(
`endif
    .clk(clk),.resetn(resetn),.boot0(1'b0),.tamper(tamper),.gpio_i(40'b0),.gpio_o(pads),.gpio_oen(oe),
    .flash_dio_i(di),.flash_dio_o(dq),.flash_dio_oen(drive),.flash_csn_o(cs),.flash_sck_o(sck),
    .flash_csn_i(1'b1),.flash_sck_i(1'b0));
`endif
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
  bit alarmSeen,blocked;
`ifdef MAPPED
  // The mapped hierarchy is flat. Only observe the vendor RAM and macro pins.
  wire [31:0] stage=chip.\soc.fabric.sram0.ram .mem[0];
  always @(negedge clk) if(resetn) begin
    if(stage==='1) $fatal(1,"firmware failed got=%h expected=%h",chip.\soc.fabric.sram0.ram .mem[2],chip.\soc.fabric.sram0.ram .mem[3]);
    if(stage===81 && oe[39] && pads[39]) alarmSeen=1;
    if(stage===82 && tamper && !oe[39]) blocked=1;
  end
`else
  wire [31:0] stage=`CORE.fabric.sram0.ram.mem[0];
  integer seconds=0,warm=0;
  always @(posedge `CORE.rtc_second) if(stopped) seconds++;
  always @(negedge `CORE.rcc_systemResetn) if(resetn) warm++;
  always @(negedge clk) if(resetn) begin
    if(stage==='1) $fatal(1,"backup failure got=%h expected=%h",`CORE.fabric.sram0.ram.mem[2],`CORE.fabric.sram0.ram.mem[3]);
    if(`CORE.pwr_sleepGrant || `CORE.pwr_stopGrant || `CORE.pwr_standbyGrant) $fatal(1,"unsafe grant");
    if(`CORE.rtc_alarm && oe[39] && pads[39]) alarmSeen=1;
    if(`CORE.bkp_tamperFlag && !oe[39]) blocked=1;
  end
`endif
  initial begin
    $readmemh("backup.hex",image);resetn=1;#1 resetn=0;repeat(8) @(negedge clk);resetn=1;
    wait(stage===81);@(negedge clk);stopped=1;
    #800000;
`ifdef MAPPED
    if(stage!==81 || pads[39]!==0 || oe[39]!==1) $fatal(1,"alarm output during pause");
`elsif EXTERNAL
    if(seconds!=4) $fatal(1,"external RTC pulses=%d",seconds);
`else
    if(seconds!=0) $fatal(1,"MPC RTC ran without slot clock");
`endif
    stopped=0;
    wait(stage===82);@(negedge clk);tamper=1;repeat(8) @(negedge clk);tamper=0;
    wait(stage===83);if(!alarmSeen || !blocked || oe[39]!==0) $fatal(1,"missing alarm or trip");
`ifdef MAPPED
    $display("PASS %0d MHz mapped MacroTop RTC/BKP retention, DBP, alarm on IO54, TAMPER on IO56, PLIC28, BDRST",`MHZ);
`else
    if(warm!=1) $fatal(1,"warm reset count %0d",warm);
    $display("PASS %0d MHz retained RTC/BKP, DBP, DMA denial, alarm pin, PLIC28, TAMPER, BDRST, stopped-clock pulses=%0d",`MHZ,seconds);
`endif
    $finish;
  end
  initial #4500000 $fatal(1,"backup timeout stage=%h fetch=%h",stage,address);
endmodule
