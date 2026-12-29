// Simulation and structural checks only. ASIC mapping uses the ICS55 9T SVT library.
`ifdef SYNTHESIS
(* blackbox *) module BUFX8_9TSVT(output Y, input A); endmodule
(* blackbox *) module CKGTX1_9TSVT(output Q, input CK, E, TE);
`else
`ifndef LIBERTY_MODELS
module BUFX8_9TSVT(output Y, input A); assign Y = A; endmodule
`endif
module CKGTX1_9TSVT(output Q, input CK, E, TE);
  reg enabled;
  always @* if (!CK) enabled <= E | TE;
  assign Q = CK & enabled;
`endif
endmodule
