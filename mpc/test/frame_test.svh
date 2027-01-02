  bit board_clock;
  always #10 board_clock=~board_clock;
  tri [108:0] pads;
  for(genvar i=0;i<28;i++) begin : external_flash
    assign pads[i+7]=test_io_oe[i] ? io_in[i] : 1'bz;
  end
  assign pads[35]=trip;
  assign pads[36]=1;
  assign pads[37]=0; // Flash XIP strap
  assign pads[62]=1; // SPI2 CS_n
  assign pads[63]=0; // TAMPER idle
  FrameTop frame(.clock(board_clock),.reset(reset),.slot_sel(5'd1),
    .pll_en(`MHZ==100),.pll_cfg(3'd1),.mgmt_en(1'b0),.mgmt_rx(1'b1),.mgmt_tx(),.user_io(pads));
  always @* clock=frame.design_clock[1];
  assign io_out=frame.designs_io_out[1];
  assign io_oe=frame.designs_io_oe[1];
  time edge_time;
  initial begin
    #1 reset=1;
    repeat(24) @(negedge board_clock);
    if(pads[34:7]!==28'bz) $fatal(1,"isolation");
    reset=0;
    wait(frame.selection_valid===1);
    @(posedge clock); edge_time=$time;
    @(posedge clock); if($time-edge_time!=1000/`MHZ) $fatal(1,"slot clock");
    wait(pads[7]===1 && gpio_en===1);
    @(negedge clock); #1 trip=1; #1;
    if(pads[7]!==1'bz) $fatal(1,"BKIN did not isolate PWM");
    repeat(4) @(posedge clock);
    trip=0;
    wait({pads[34:21],pads[8:7]}===16'h55aa && gpio_en===16'hffff);
    if(pads[61:38]!==24'h9655aa || io_oe[54:31]!==24'hffffff) $fatal(1,"GPIO B/C frame");
    if(frame.pll_failed!==0) $fatal(1,"clock monitor");
    @(negedge board_clock); reset=1;
    repeat(24) @(negedge board_clock);
    if(pads[61:38]!==24'bz || pads[34:7]!==28'bz || clock!==0 || io_oe!==0) $fatal(1,"slot did not isolate");
    $display("PASS FrameTop slot 1, %0d MHz, XIP, DMA, BKIN, GPIO and isolation",`MHZ);
    $finish;
  end
