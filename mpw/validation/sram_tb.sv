`timescale 1ns/1ps
module sram_tb;
  localparam N = `DEPTH, AW = $clog2(N);
  reg clk = 0, ceb = 1, gweb = 1;
  reg [AW-1:0] a = 0;
  reg [31:0] d = 0, web = '1;
  wire [31:0] q;
  integer fault, cycles = 0, reads = 0, masks = 0;
  // Same vectors for clean and faulty runs. No access to the memory array.
  wire [AW-1:0] addr = (fault == 1 && a == N-1) ? 0 : a;
  wire [31:0] enables = (fault == 2 && a == 1 && web != 0) ? web | 32'h80000000 :
                        (fault == 4 && a == 0 && web == 32'hfffffffe) ? web & ~32'h2 : web;
  wire [31:0] observed = (fault == 3 && a == 0 && gweb) ? q & ~32'h1 : q;
  `MACRO dut(.CLK(clk), .CEB(ceb), .GWEB(gweb), .A(addr), .D(d),
             .WEB(enables), .Q(q), .MARE(1'b0), .MAR(4'b0));
  always #5 clk = ~clk;

  string phase;
  reg [31:0] last_q;
  task automatic step(input integer index, input bit off, rd,
                      input [31:0] value, inhibit);
    begin
      if (index < 0 || index >= N) $fatal(1, "address %d", index);
      @(negedge clk);
      a = index; ceb = off; gweb = rd; d = rd ? ~value : value; web = inhibit;
      @(posedge clk); #3;
      cycles = cycles + 1;
      if (!off && rd) begin
        reads = reads + 1;
        last_q = value;
      end
      if (!off && !rd && inhibit == 0) last_q = value;
      if ((off || rd || inhibit == 0) && observed !== last_q)
        $fatal(1, "MISMATCH fault=%0d phase=%s addr=%0d cycle=%0d expected=%08h got=%08h web=%08h",
               fault, phase, index, cycles, last_q, observed, web);
    end
  endtask
  task automatic wr(input integer index, input [31:0] value);
    step(index, 0, 0, value, 0);
  endtask
  task automatic rd(input integer index, input [31:0] value);
    step(index, 0, 1, value, '1);
  endtask
  function automatic [31:0] pattern(input integer index);
    pattern = 32'h96a53c69 ^ (index * 32'h9e3779b9);
  endfunction
  integer i, j, k;
  reg [31:0] p, b;
  initial begin
    if (!$value$plusargs("fault=%d", fault)) fault = 0;
    phase = "march";
    for (i=0; i<N; i++) wr(i, 0);
    for (j=0; j<4; j++) begin
      for (i=0; i<N; i++) begin
        k = j < 2 ? i : N-1-i;
        rd(k, {32{j[0]}});
        wr(k, {32{~j[0]}});
      end
    end
    for (i=0; i<N; i++) rd(i, 0);
    if (cycles != 10*N || reads != 5*N) $fatal(1, "March count");
    $display("March C- PASS ops=%0d", cycles);

    phase = "burst";
    for (i=0; i<N; i++) wr(i, pattern(i));
    for (i=N-1; i>=0; i--) rd(i, pattern(i));
    phase = "hold";
    for (i=0; i<N; i++) begin
      step(i, 1, 0, ~pattern(i), 0);
      step(i, 1, 1, pattern(i), 0);
    end
    for (i=0; i<N; i++) begin
      step(i, 0, 0, ~pattern(i), '1);
      rd(i, pattern(i));
    end
    $display("Burst/hold PASS depth=%0d", N);

    phase = "mask";
    for (i=0; i<N; i++) begin
      p = pattern(i);
      for (j=0; j<32; j++) begin
        b = 32'h1 << j;
        step(i, 0, 0, ~p, ~b); rd(i, p ^ b);
        step(i, 0, 0, ~(p ^ b), ~b); rd(i, p);
        masks = masks + 2;
      end
    end
    for (i=0; i<N; i++) rd(i, pattern(i));
    if (masks != N*64 || cycles != N*145 || reads != N*72) $fatal(1, "coverage count");
    $display("PASS depth=%0d cycles=%0d reads=%0d masks=%0d", N, cycles, reads, masks);
    $finish;
  end
endmodule
