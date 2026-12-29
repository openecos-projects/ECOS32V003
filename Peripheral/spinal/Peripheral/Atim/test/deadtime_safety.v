module deadtime_safety(input clk, resetn, direction, allow, input [15:0] ticks, output safe);
  wire main, comp;
  DeadTime pair(direction, allow, ticks, main, comp, clk, resetn);
  reg pastValid, pastAllow, pastDirection, delayRequested;
  always @(posedge clk or negedge resetn) begin
    if (!resetn) begin
      pastValid <= 0;
      pastAllow <= 0;
      pastDirection <= 0;
      delayRequested <= 0;
    end else begin
      pastValid <= 1;
      pastAllow <= allow;
      pastDirection <= direction;
      delayRequested <= (ticks != 0) && (!pastAllow || direction != pastDirection);
    end
  end
  assign safe = !(main && comp) && (!(main || comp) ||
    (pastValid && pastAllow && main == pastDirection && !delayRequested));
endmodule
