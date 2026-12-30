`timescale 1ns/1ps
module channels_tb;
  bit clock,reset;
  wire [108:0] io_in,io_out,io_oe;
  MacroTop dut(.*);
  always #(500.0/`MHZ) clock=!clock;
  wire [39:0] gpio={io_out[54:31],io_out[27:14],io_out[1:0]};
  wire [39:0] oe={io_oe[54:31],io_oe[27:14],io_oe[1:0]};
  wire [39:0] board=((gpio & oe) | ~oe) & ~(40'h40000 & {40{gpio[39] && oe[39] && !oe[38]}});
  wire [3:0] drive={io_oe[13:12],io_oe[5:4]},dq={io_out[13:12],io_out[5:4]};
  wire cs=io_out[3],sck=io_out[2];
  reg [7:0] image[0:4095];
  reg [23:0] address;
  integer quads=0,count=0,serialN=0;
  always @(posedge sck or posedge cs) begin
    if(cs) begin quads=0;count=0;address=0;serialN=0;end
    else if(drive==15) begin if(quads<6) address={address[19:0],dq};quads++;end
    else if(quads==8) count++;else serialN++;
  end
  reg [3:0] sample;
  always @* begin
    sample=serialN==15 ? 4'hf : 4'hd;
    if(quads==8 && count>4) sample=image[(address+(count-5)/2)&4095] >> (count[0]?4:0);
  end
  assign io_in={53'b0,board[21],board[39:16],3'b010,board[15:2],sample[3:2],6'b0,sample[1:0],2'b0,board[1:0]};
  integer nextPin=0;
  always @(negedge clock) if(!reset) begin
    if(gpio[15:0]===16'hdead && oe[15:0]===16'hffff) $fatal(1,"firmware failure pin=%0d got=%h expected=%h",nextPin,dut.soc.fabric.sram0.ram.mem[2],dut.soc.fabric.sram0.ram.mem[3]);
    if(nextPin<40 && (gpio&oe)===(40'b1<<nextPin)) begin
      if(oe!==(nextPin<16 ? 40'hffff : nextPin<32 ? 40'hffff0000 : 40'hff00000000)) $fatal(1,"unexpected OE");
      nextPin++;
    end
  end
  initial begin
    $readmemh("channels.hex",image);
    #1 reset=1;repeat(24) @(negedge clock);reset=0;
    wait(oe[15:0]===16'hffff && gpio[15:0]===16'h6d39);
    if(nextPin!=40) $fatal(1,"walk incomplete");
    $display("PASS %0d MHz MacroTop GPIO0..39 pin walk, RCC upper gates, DMA 32..51, GTIM2/3 matrix, SPI1 to SPI2 and I2C stretch isolation",`MHZ);$finish;
  end
  initial #3000000 $fatal(1,"timeout nextPin=%d fetch=%h",nextPin,address);
endmodule
