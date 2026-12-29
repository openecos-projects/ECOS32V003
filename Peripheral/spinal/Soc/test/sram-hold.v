// ICS55 pre-layout mapping only. Model sufficient min delay at the registered
// SRAM command pins. Re-optimize with actual clock skew and routed parasitics.
`define RAM_HOLD_MAP(NAME, CELL, AW) \
module NAME(input CLK, CEB, GWEB, MARE, input [3:0] MAR, \
            input [AW-1:0] A, input [31:0] D, WEB, output [31:0] Q); \
  wire [AW+65:0] original = {CEB,GWEB,A,D,WEB}; \
  wire [AW+65:0] middle, delayed; \
  genvar n; generate for(n=0;n<AW+66;n=n+1) begin: delays \
    DEL4X1_9TSVT d0(.A(original[n]),.Y(middle[n])); \
    DEL4X1_9TSVT d1(.A(middle[n]),.Y(delayed[n])); \
  end endgenerate \
  CELL _TECHMAP_REPLACE_(.CLK(CLK),.MARE(MARE),.MAR(MAR),.Q(Q), \
    .CEB(delayed[AW+65]),.GWEB(delayed[AW+64]),.A(delayed[AW+63:64]), \
    .D(delayed[63:32]),.WEB(delayed[31:0])); \
endmodule
`RAM_HOLD_MAP(hold8, ics55_ecos_sram_2048x32_m8, 11)
`RAM_HOLD_MAP(hold12, ics55_ecos_sram_3072x32_m8, 12)
