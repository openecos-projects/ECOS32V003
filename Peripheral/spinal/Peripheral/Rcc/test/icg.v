// Simulation and structural checks only. ASIC mapping uses the ICS55 9T SVT library.
`ifdef SYNTHESIS
(* blackbox *) module CLKMX2X1_9TSVT(output Y, input A, B, S); endmodule
(* blackbox *) module BUFX8_9TSVT(output Y, input A); endmodule
(* blackbox *) module CKGTX1_9TSVT(output Q, input CK, E, TE);
`else
`ifndef LIBERTY_MODELS
module CLKMX2X1_9TSVT(output Y, input A, B, S); assign Y = S ? B : A; endmodule
module BUFX8_9TSVT(output Y, input A); assign Y = A; endmodule
`endif
module CKGTX1_9TSVT(output Q, input CK, E, TE);
  reg enabled;
  always @* if (!CK) enabled <= E | TE;
  assign Q = CK & enabled;
`endif
endmodule
