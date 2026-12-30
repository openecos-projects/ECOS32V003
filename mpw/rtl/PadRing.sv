// Power, POC, filler and corner masters are inserted during floorplanning.
module PadRing(inout wire [45:0] pins, input wire [45:0] dout, oe, output wire [45:0] din);
    for (genvar i=0;i<46;i=i+1) begin : port
        (* keep, dont_touch = "true" *) PDBSDU pad (
            .PAD(pins[i]), .C(din[i]), .A(dout[i]), .OE(oe[i]), .IE(1'b1),
            .S2(1'b0), .S1(1'b1), .S0(1'b1), .PU(1'b0), .PD(1'b0), .ST(1'b0));
    end
endmodule
