  localparam logic [31:0] DESIGN_PRESENT = 32'h2;
  assign design_present = DESIGN_PRESENT;
  for (genvar s=0;s<32;s++) begin : slots
    if(s==1) begin : occupied
      MacroTop dut(.clock(design_clock[s]),.reset(design_reset[s]),.io_in(payload_in),
                   .io_out(designs_io_out[s]),.io_oe(designs_io_oe[s]));
    end else begin : empty
      assign designs_io_out[s]='0;
      assign designs_io_oe[s]='0;
    end
  end
