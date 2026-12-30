`timescale 1ns/1ps
// mpc109-v1. The Frame supplies the selected slot clock, reset and pad cells.
module MacroTop (
  input wire clock,
  input wire reset,
  input wire [108:0] io_in,
  output wire [108:0] io_out,
  output wire [108:0] io_oe
);
  wire [39:0] gpio_out, gpio_oe;
  wire [3:0] flash_out, flash_oe;
  wire fsck, fcs, fsck_oe, fcs_oe;
  Soc soc (
    .clk(clock), .resetn(~reset), .bkin(io_in[28]), .slaveCsn(io_in[29]), .boot0(io_in[30]),
    .slaveCsn2(io_in[55]), .tamper(io_in[56]),
    .gpio_i({io_in[54:31],io_in[27:14],io_in[1:0]}), .gpio_o(gpio_out), .gpio_oen(gpio_oe),
    .flash_sck_i(io_in[2]), .flash_sck_o(fsck), .flash_sck_oen(fsck_oe),
    .flash_csn_i(io_in[3]), .flash_csn_o(fcs), .flash_csn_oen(fcs_oe),
    .flash_dio_i({io_in[13:12],io_in[5:4]}), .flash_dio_o(flash_out), .flash_dio_oen(flash_oe)
  );
  // Asynchronous isolation must work even when the slot clock stops high.
  // Flash SCK is reset in its driver. Keep logical pins 6..11 unused.
  assign io_out[108:55] = 54'b0;
  assign io_out[54:31] = reset ? 24'b0 : gpio_out[39:16];
  assign io_out[30:28] = 3'b0;
  assign io_out[27:12] = reset ? 16'b0 : {gpio_out[15:2],flash_out[3:2]};
  assign io_out[11:6] = 6'b0;
  assign io_out[5:3] = reset ? 3'b0 : {flash_out[1:0],fcs};
  assign io_out[2] = fsck;
  assign io_out[1:0] = reset ? 2'b0 : gpio_out[1:0];
  assign io_oe = reset ? 109'b0 : {54'b0,gpio_oe[39:16],3'b0,gpio_oe[15:2],flash_oe[3:2],6'b0,
                                  flash_oe[1:0],fcs_oe,fsck_oe,gpio_oe[1:0]};
endmodule
