`timescale 1ns/1ps
module isp_tb #(parameter bit PLL=0);
  localparam realtime BIT_NS = 1.0e9 / 115200;
  localparam integer SIZE = `IMAGE_BYTES;
  reg [7:0] packet [0:SIZE+11];
  reg clkin = 0, lsi = 0, por_n = 0, nrst_n = 0, rx = 1;
  wire [39:0] gpio;
  wire [3:0] flash_dq;
  wire flash_sck, flash_csn;
  wire tx = gpio[0];
  always #(PLL ? 20 : 5) clkin = ~clkin;
  always #12500 lsi = ~lsi;

  ChipTop dut(.clkin(clkin), .lsi(lsi), .por_n(por_n), .nrst_n(nrst_n),
              .pll_mode(PLL), .boot0(1'b1), .tamper(1'b0), .bkin(1'b0),
              .spi1_csn(1'b1), .spi2_csn(1'b1), .gpio(gpio),
              .flash_dq(flash_dq), .flash_sck(flash_sck), .flash_csn(flash_csn));

  // Disconnect the board briefly during POR to check pad isolation directly.
  reg connected = 0;
  assign gpio[1] = connected ? rx : 1'bz;
  assign (pull1, pull0) gpio[0] = connected ? 1'b1 : 1'bz;
  assign (pull1, pull0) gpio[39:2] = connected ? 38'b0 : {38{1'bz}};
  assign (pull1, pull0) flash_csn = connected ? 1'b1 : 1'bz;
  assign (pull1, pull0) flash_sck = connected ? 1'b0 : 1'bz;
  assign (pull1, pull0) flash_dq = connected ? 4'hf : 4'hz;

  // No NOR model. Catch even a transient select, clock or unknown pin state.
  always @(flash_csn or flash_sck or flash_dq or nrst_n)
    if (nrst_n && {flash_csn,flash_sck,flash_dq} !== 6'b10_1111)
      $fatal(1,"Unexpected Flash pins CS=%b SCK=%b DQ=%b",flash_csn,flash_sck,flash_dq);

  task automatic send(input [7:0] data);
    rx = 0; #(BIT_NS);
    for (integer i=0; i<8; i++) begin
      rx = data[i]; #(BIT_NS);
    end
    rx = 1; #(BIT_NS);
  endtask

  task automatic receive(input [7:0] expected);
    reg [7:0] data;
    @(negedge tx); #(BIT_NS/2);
    if (tx !== 1'b0) $fatal(1,"Bad UART start bit for %02h",expected);
    for (integer i=0; i<8; i++) begin
      #(BIT_NS); data[i] = tx;
    end
    #(BIT_NS);
    if (data !== expected || tx !== 1'b1)
      $fatal(1,"UART got %02h expected %02h stop=%b",data,expected,tx);
    $display("UART %02h at %0t",data,$time);
  endtask

  task automatic transfer(input bit corrupt);
    // Arm RX before the last host stop bit, since the ROM can reply during it.
    fork
      begin
        for (integer i=0; i<12; i++) send(packet[i]);
      end
      receive(8'h47);
    join
    fork
      begin
        // Flip the low immediate bit of li t1,'K' while retaining the good CRC.
        // A stale copy of the rejected program would send J after the retry.
        for (integer i=0; i<SIZE; i++)
          send(packet[12+i] ^ ((corrupt && i==6) ? 8'h10 : 8'h00));
      end
      receive(corrupt ? 8'h15 : 8'h06);
    join
  endtask

  initial begin
    $readmemh("packet.hex",packet);
    repeat (10) @(negedge clkin);
    if ({gpio,flash_csn,flash_sck,flash_dq} !== {46{1'bz}})
      $fatal(1,"Pads driven during POR GPIO=%h CS=%b SCK=%b DQ=%h",gpio,flash_csn,flash_sck,flash_dq);
    connected = 1;
    repeat (10) @(negedge clkin);
    por_n = 1;
    repeat (20) @(negedge clkin);
    nrst_n = 1;
    receive(8'h52);
    transfer(1);
    receive(8'h52);
    transfer(0);
    receive(8'h4b);
`ifdef LOGIC_BOOT
    $display("PASS logic ROM UART ISP 100 MHz 115200 8N1 BOOT0=1 no Flash CRC reject/retry SRAM K PLL=%b",PLL);
`else
    $display("PASS MPW UART ISP 100 MHz 115200 8N1 BOOT0=1 no Flash CRC reject/retry SRAM K PLL=%b",PLL);
`endif
    $finish;
  end

  initial begin
    #((2*(12+SIZE)+12)*10*BIT_NS + 500000);
    $fatal(1,"ISP timeout TX=%b RX=%b",tx,gpio[1]);
  end
endmodule
