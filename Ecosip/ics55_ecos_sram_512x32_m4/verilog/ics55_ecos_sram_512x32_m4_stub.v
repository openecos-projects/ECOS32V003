`resetall
`timescale 10ps/1ps
`celldefine

module ics55_ecos_sram_512x32_m4 (
`ifdef POWER_PIN
    VSS,
    VDD,
`endif
    MAR,
    D,
    Q,
    MARE,
    GWEB,
    A,
    WEB,
    CLK,
    CEB
  );


  input [8:0] A;
  input CEB;
  input CLK;
  input [31:0] D;
  input GWEB;
  input [3:0] MAR;
  input MARE;
  input [31:0] WEB;
  output [31:0] Q;
`ifdef POWER_PIN
  inout VSS;
  supply0 VSS;
  inout VDD;
  supply1 VDD;
`endif



endmodule
`endcelldefine



