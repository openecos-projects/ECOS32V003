`timescale 1ns/1ps
// Both board configurations deliver a fixed 100 MHz system clock. The strap
// must be stable before POR release and must not change while powered up.
module ChipTop (
    input wire clkin, lsi, por_n, nrst_n, pll_mode, boot0, tamper, bkin, spi1_csn, spi2_csn,
    inout wire [39:0] gpio,
    inout wire [3:0] flash_dq,
    inout wire flash_sck, flash_csn
);
    wire ref_clk, slow_clk, power_ok, reset_n, mode, boot, trip, brake, cs1, cs2;
    (* keep, dont_touch = "true" *) POSCXFR p_clk (.XIN(clkin), .XOUT(), .XC(ref_clk), .E(1'b1));
    wire [8:0] inputs = {lsi,por_n,nrst_n,pll_mode,boot0,tamper,bkin,spi1_csn,spi2_csn};
    wire [8:0] sensed;
    assign {slow_clk,power_ok,reset_n,mode,boot,trip,brake,cs1,cs2} = sensed;
    for (genvar i=0;i<9;i=i+1) begin : input_bank
        (* keep, dont_touch = "true" *) PDISDU pad (
            .PAD(inputs[i]), .IE(1'b1), .ST(1'b0), .PU(1'b0), .PD(1'b0), .C(sensed[i]));
    end

    wire pll_clk, pll_en, selected, ready, fault, sys_clk;
    // The 100 MHz direct input is outside PLL REFCLK limits. Keep REFCLK
    // quiet in this mode. No clock source handoff during execution.
    wire pll_ref = mode && ref_clk;
`ifdef MPW_SIM_SUPPLIES
    supply1 avdd, dvdd, drv_vdd;
    supply0 avss, dvss, drv_vss;
`endif
    (* keep, dont_touch = "true" *) PLL_TOP u_pll (
`ifdef MPW_SIM_SUPPLIES
        .AVDD(avdd), .AVSS(avss), .DVDD(dvdd), .DVSS(dvss), .DVDD_DRV(drv_vdd), .DVSS_DRV(drv_vss),
`else
        // The physical power pins are assigned by the chip PDN specification.
        .AVDD(), .AVSS(), .DVDD(), .DVSS(), .DVDD_DRV(), .DVSS_DRV(),
`endif
        .REFCLK(pll_ref), .BP(1'b0), .N(8'd32), .OD(2'd3), .SELECT(1'b0), .EN(pll_en),
        .CKOUT1(pll_clk), .CKOUT2(), .CKTST());
    ClockSystem clocks(.clkin(ref_clk), .por_n(power_ok), .pll_mode(mode), .pll_clk(pll_clk),
                       .pll_en(pll_en), .sys_clk(selected), .ready(ready), .fault(fault));
    // Keep the unqualified source away from the CPU and cold-reset synchronizers.
    (* keep, dont_touch = "true" *) CKGTX1_9TSVT root_gate (.CK(selected),.E(ready),.TE(1'b0),.Q(sys_clk));

    wire [45:0] dout, oe, din;
    wire pad_active;
    Soc soc(.clk(sys_clk), .resetn(power_ok), .nrstn(reset_n && !fault), .pllMode(mode),
        .padActive(pad_active), .lsi(slow_clk), .boot0(boot), .tamper(trip), .bkin(brake),
        .slaveCsn(cs1), .slaveCsn2(cs2), .gpio_i(din[39:0]), .gpio_o(dout[39:0]), .gpio_oen(oe[39:0]),
        .flash_dio_i(din[43:40]), .flash_dio_o(dout[43:40]), .flash_dio_oen(oe[43:40]),
        .flash_sck_i(din[44]), .flash_sck_o(dout[44]), .flash_sck_oen(oe[44]),
        .flash_csn_i(din[45]), .flash_csn_o(dout[45]), .flash_csn_oen(oe[45]));
    // Assert isolation even with the clock stopped. The board holds CS_n high
    // while all chip drivers are released. Readback stays enabled for open drain.
    wire allow_drive = power_ok && reset_n && ready && !fault && pad_active;
    PadRing outputs(.pins({flash_csn,flash_sck,flash_dq,gpio}), .dout(dout),
                    .oe(oe & {46{allow_drive}}), .din(din));
endmodule
