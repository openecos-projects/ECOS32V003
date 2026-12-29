`timescale 1ns/1ps
// mpc109-v1. The Frame supplies the selected slot clock, reset and pad cells.
module MacroTop (
  input wire clock,
  input wire reset,
  input wire [108:0] io_in,
  output wire [108:0] io_out,
  output wire [108:0] io_oe
);
  wire [15:0] gpio_out, gpio_oe;
  wire [3:0] flash_out, flash_oe, psram_out, psram_oe;
  wire fsck, fcs, fsck_oe, fcs_oe, psck, pcs, psck_oe, pcs_oe;
  Soc soc (
    .clk(clock), .resetn(~reset), .bkin(io_in[28]), .slaveCsn(io_in[29]), .boot0(io_in[30]),
    .gpio_i({io_in[27:14],io_in[1:0]}), .gpio_o(gpio_out), .gpio_oen(gpio_oe),
    .flash_sck_i(io_in[2]), .flash_sck_o(fsck), .flash_sck_oen(fsck_oe),
    .flash_csn_i(io_in[3]), .flash_csn_o(fcs), .flash_csn_oen(fcs_oe),
    .flash_dio_i({io_in[13:12],io_in[5:4]}), .flash_dio_o(flash_out), .flash_dio_oen(flash_oe),
    .psram_sck_i(io_in[6]), .psram_sck_o(psck), .psram_sck_oen(psck_oe),
    .psram_csn_i(io_in[7]), .psram_csn_o(pcs), .psram_csn_oen(pcs_oe),
    .psram_dio_i(io_in[11:8]), .psram_dio_o(psram_out), .psram_dio_oen(psram_oe)
  );
  // Asynchronous isolation must work even when the slot clock stops high.
  // Both SCK enables are already asynchronously cleared inside the QSPI drivers.
  // Keep the external reset off the two clock AND gates. OE isolates every pin.
  assign io_out[108:28] = 81'b0;
  assign io_out[27:7] = reset ? 21'b0 : {gpio_out[15:2],flash_out[3:2],psram_out,pcs};
  assign io_out[6] = psck;
  assign io_out[5:3] = reset ? 3'b0 : {flash_out[1:0],fcs};
  assign io_out[2] = fsck;
  assign io_out[1:0] = reset ? 2'b0 : gpio_out[1:0];
  assign io_oe = reset ? 109'b0 : {81'b0,gpio_oe[15:2],flash_oe[3:2],psram_oe,
                                  pcs_oe,psck_oe,flash_oe[1:0],fcs_oe,fsck_oe,gpio_oe[1:0]};
endmodule
