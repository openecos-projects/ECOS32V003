`timescale 1ns/1ps
// Test Frame control RTL with ideal clocks, independent of PLL model free-running behavior.
module WatchdogClockTb;
  bit board, pll, stop_board, stop_pll;
  logic request;
  wire gate, failed, slot_clock, reset;
  always #10 if (!stop_board) board = !board;
  always #5 if (!stop_pll) pll = !pll;
  FramePllControl ctrl(.board_clock(board), .request(request), .pll_clock(pll),
    .reference_clock(), .pll_enable(), .gate_enable(gate), .failed(failed));
  FrameClockGate slot(.clock(pll), .enable(gate), .direct(1'b0),
    .gated_clock(slot_clock), .slot_reset(reset));
  integer slot_edges = 0, saved, ticks;
  always @(posedge slot_clock) slot_edges++;
  initial begin
    #1 request = 0;
    repeat (24) @(negedge board);
    request = 1;
    wait (reset === 0);
    repeat (100) @(posedge slot_clock);
    @(negedge board); #1;
    stop_board = 1; stop_pll = 1; saved = slot_edges;
    #10000;
    if (slot_edges != saved || failed !== 0 || reset !== 0)
      $fatal(1,"unexpected state during simultaneous stop");
    $display("OBSERVED both clocks stopped for 10 us: no slot edges, no failure flag, no reset");
    stop_board = 0;
    ticks = 0;
    while (failed !== 1 && ticks < 40) begin @(posedge board); #1; ticks++; end
    if (failed !== 1 || reset !== 1 || gate !== 0 || slot_edges != saved)
      $fatal(1,"board clock did not detect PLL stall");
    $display("PASS board resumed with PLL stalled: fault and isolation after %0d board edges",ticks);
    stop_pll = 0;
    repeat (100) @(posedge board);
    if (failed !== 1 || reset !== 1 || slot_edges != saved) $fatal(1,"unexpected automatic restart");
    @(negedge board); request = 0;
    repeat (24) @(negedge board); request = 1;
    wait (reset === 0);
    if (failed !== 0 || slot_edges < saved+2) $fatal(1,"restart failed");
    $display("PASS explicit restart required after latched fault");
    $finish;
  end
  initial #100000 $fatal(1,"timeout");
endmodule
