// Flash boot must make progress with the CPU-only ROM target unavailable.
module flash_stall;
  MacroTb bench();
  initial begin
    force bench.dut.soc.fabric.xbar.rom_axi_ar_ready = 1'b0;
    force bench.dut.soc.fabric.xbar.rom_axi_r_valid = 1'b0;
  end
endmodule
