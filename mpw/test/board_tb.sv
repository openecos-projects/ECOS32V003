`timescale 1ns/1ps
module board_tb;
  localparam PLL=`MODE;
  bit clk,lsi,por_n,nrst_n,tamper,stop;
  always #(PLL ? 20 : 5) if(!stop) clk=!clk;
  always #12500 lsi=!lsi;
  wire [39:0] gpio;
  wire [3:0] dq;
  wire sck,cs;
  tri1 pulled_cs;
  tran link_cs(pulled_cs,cs);
  pulldown(sck);
  ChipTop chip(.clkin(clk),.lsi(lsi),.por_n(por_n),.nrst_n(nrst_n),.pll_mode(PLL!=0),
               .boot0(1'b0),.tamper(tamper),.bkin(1'b0),.spi1_csn(1'b1),.spi2_csn(1'b1),
`ifdef FLAT_IO
`define PIN(i) .gpio_``i(gpio[i])
               `PIN(0),`PIN(1),`PIN(2),`PIN(3),`PIN(4),`PIN(5),`PIN(6),`PIN(7),`PIN(8),`PIN(9),
               `PIN(10),`PIN(11),`PIN(12),`PIN(13),`PIN(14),`PIN(15),`PIN(16),`PIN(17),`PIN(18),`PIN(19),
               `PIN(20),`PIN(21),`PIN(22),`PIN(23),`PIN(24),`PIN(25),`PIN(26),`PIN(27),`PIN(28),`PIN(29),
               `PIN(30),`PIN(31),`PIN(32),`PIN(33),`PIN(34),`PIN(35),`PIN(36),`PIN(37),`PIN(38),`PIN(39),
`undef PIN
               .flash_dq_0(dq[0]),.flash_dq_1(dq[1]),.flash_dq_2(dq[2]),.flash_dq_3(dq[3]),
`else
               .gpio(gpio),.flash_dq(dq),
`endif
               .flash_sck(sck),.flash_csn(cs));
  wire [7:0] stage=gpio[39:32];
  reg [7:0] image[0:4095];
  reg [31:0] header;
  reg [7:0] opcode;
  reg [3:0] response;
  integer edge_n, addr_n, dummy, frame=0, boots=0, fast=0, safe=0;
  time rising;
  bit restored, corrupt;
  reg [11:0] bad_addr;
  initial corrupt=$value$plusargs("bad_addr=%h",bad_addr);
`ifdef GATE
  // Simulation-only rails. LEF/DEF connectivity is audited independently.
  initial begin
    force chip.u_pll.AVDD=1; force chip.u_pll.AVSS=0;
    force chip.u_pll.DVDD=1; force chip.u_pll.DVSS=0;
    force chip.u_pll.DVDD_DRV=1; force chip.u_pll.DVSS_DRV=0;
  end
  wire active = por_n && nrst_n;
`else
  wire active = por_n && nrst_n && chip.pad_active;
`endif
  // The board releases DQ immediately at CS deassertion. The aggregate
  // transport delay from falling SCK to the next data group is 13 ns.
  assign dq = !cs && active ? response : 4'hz;
  always @(negedge cs) if(active) begin
    frame++; edge_n=0; addr_n=0; dummy=0; header=0; opcode=0; response=4'hz;
    if(sck!==0) $fatal(1,"CS start");
  end
  always @(negedge active) frame=0;
  always @(posedge sck) if(!cs && active) begin
    rising=$time; edge_n++;
    if(frame==1) begin
      if(dq!==15) $fatal(1,"CRM exit %h",dq);
      if(edge_n==8) boots++;
    end else if(frame<=7 && edge_n<=8) begin
      opcode={opcode[6:0],dq[0]};
      if(edge_n==8) case(frame)
        2:if(opcode!==8'hab) $fatal(1,"wake");
        3:if(opcode!==8'h05) $fatal(1,"busy");
        4:if(opcode!==8'h66) $fatal(1,"reset enable");
        5:if(opcode!==8'h99) $fatal(1,"reset");
        6:if(opcode!==8'h35) $fatal(1,"status");
        7:if(opcode!==8'heb) $fatal(1,"QE %h",opcode);
      endcase
    end else if(frame>6 && addr_n<8) begin
      header={header[27:0],dq}; addr_n++;
      if(addr_n==8 && (header[7:0]!==8'ha0 || header[31:20]!==0)) $fatal(1,"header %h",header);
    end else if(frame>6) dummy++;
  end
  always @(negedge sck) if(!cs && active && edge_n>0) begin : launch
    integer i;
    if($time-rising==20) begin safe++; if(fast) restored=1; end
    else if($time-rising==10 && frame>6 && boots==1) fast++;
    else $fatal(1,"SCK invalid high %d frame %d boot %d",$time-rising,frame,boots);
    if((frame==3 || frame==6) && edge_n>=8)
      response <= #13 {2'bzz,(frame==6 && edge_n==14),1'bz};
    if(frame>6 && dummy>=4) begin
      i=dummy-4;
      // A negative test corrupts only the readback of the fast probe.
      if (corrupt && fast && !restored && header[19:8]==bad_addr && i<8)
        response <= #13 4'h0;
      else response <= #13 image[(header[19:8]+i/2)&4095] >> (i%2 ? 0 : 4);
    end
  end
  always @(posedge clk) if(active && stage===8'hee) begin
    if(!corrupt || !fast || !restored)
      $fatal(1,"firmware failed boots=%d",boots);
    $display("PASS SRAM probe detected wrong NOR data, restored 25 MHz before returning to XIP");
    $finish;
  end
  task automatic isolated;
    #2;
`ifndef GATE
    if(chip.allow_drive!==0) $fatal(1,"drivers allowed during isolation");
`endif
    if(gpio!==40'bz || dq!==4'bz || cs!==1 || sck!==0)
      $fatal(1,"isolation GPIO=%h DQ=%h CS=%b SCK=%b",gpio,dq,cs,sck);
  endtask
  initial begin
    $readmemh("image.hex",image);
    #1;por_n=1;#1;por_n=0;
    repeat(10) @(negedge clk);isolated();
    nrst_n=1;repeat(3) @(negedge clk);por_n=1;
    wait(cs===0);if(PLL && $time<21000) $fatal(1,"early PLL release");
`ifdef CPU_MARCH
    wait(stage===8'h61);
    wait(stage===8'h62);
    wait(stage===8'h63);
    if(fast || !safe || boots!=1) $fatal(1,"invalid boot trace");
    $display("PASS ChipTop PLL=%0d Darch March C- SRAM0=2048 SRAM1=3072 words, byte/halfword masks at bank boundary",PLL);
`else
    wait(stage===8'h81);#2;
    if(corrupt || gpio!==40'h815aa5a55a || !fast || !safe) $fatal(1,"GPIO or XIP timing %h %d",gpio,fast);
    @(posedge clk);#1;nrst_n=0;isolated();
`ifdef GATE
    $display("PASS mapped ChipTop PLL=%0d GPIO40 SRAM0/1 XIP 13ns 25/50MHz and NRST isolation",PLL);
`else
    repeat(6) @(negedge clk);nrst_n=1;
    wait(stage===8'h82);#2;tamper=1;repeat(8) @(negedge clk);tamper=0;
    wait(stage===8'h83);
    if(!PLL) begin
      @(posedge clk);#1;stop=1;#240000;isolated();stop=0;
    end
    wait(stage===8'h84);
    if(boots!=3) $fatal(1,"boot count %d",boots);
    if(PLL) begin
      force chip.pll_clk=1'b1;
      repeat(8) @(posedge clk);isolated();
      if(!chip.fault) $fatal(1,"PLL loss not latched");
      release chip.pll_clk;
    end else begin
      @(posedge clk);#1;stop=1;por_n=0;isolated();
    end
    $display("PASS MPW PLL=%0d 100MHz boots=%0d GPIO40 SRAM0/1 XIP 13ns 25/50MHz safe=%0d fast=%0d NRST TAMPER IWDG isolation",PLL,boots,safe,fast);
`endif
`endif
    $finish;
  end
`ifdef CPU_MARCH
  initial #30000000 $fatal(1,"CPU March timeout stage=%h",stage);
`else
  initial #2400000 $fatal(1,"timeout mode=%b stage=%h boots=%d frame=%d addr=%h",PLL,stage,boots,frame,header);
`endif
endmodule
