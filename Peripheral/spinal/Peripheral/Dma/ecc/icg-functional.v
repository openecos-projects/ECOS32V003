// Functional equivalent of ICS55's low-transparent, positive-edge ICG.
// The Yosys Liberty importer skips ICGs. No timing checks or SDF here.
module CKGTX0P5_9TSVT(output Q, input CK, E, TE);
  reg enable;
  always @* if (!CK) enable <= E | TE;
  assign Q = CK & enable;
endmodule
