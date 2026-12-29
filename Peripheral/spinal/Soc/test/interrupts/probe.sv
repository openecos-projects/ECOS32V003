// Standalone bus observations. No SoC or CPU RTL is replaced.
module interrupt_probe;
  reg clock = 0;
  always #(500.0/`MHZ) clock = !clock;
  reg reset = 1;
  axi_if p();
  axi_if c();
  reg [31:0] irq = 0;
  wire eip, tip, sip;
  darch_plic plic(.clock(clock), .reset(reset), .irq_src(irq), .irq_cpu(eip), .axi_s(p));
  darch_clint #(.SYS_CLOCK_MHZ(`MHZ)) clint(.sys_clk(clock), .rst_n(!reset),
    .clint_sip(sip), .clint_tip(tip), .axi_s(c));
  localparam [31:0] PRIORITY1=32'he1000004, ENABLE=32'he1002000, CLAIM=32'he1200004;
  integer errors = 0, writes = 0, responses = 0;
  always @(posedge clock) begin
    if (p.wvalid && p.wready) writes <= writes + 1;
    if (p.bvalid && p.bready) responses <= responses + 1;
  end
  task automatic check(input logic ok, input [8*72-1:0] label_text);
    begin
      if (ok !== 1'b1) begin
        errors = errors + 1;
        $display("FAIL %0s", label_text);
      end else $display("PASS %0s", label_text);
    end
  endtask
  task automatic tick;
    begin @(posedge clock); #1; end
  endtask
  task automatic pwrite(input [31:0] addr, input [31:0] data);
    begin
      p.awaddr=addr; p.awvalid=1;
      while (!p.awready) tick();
      tick(); p.awvalid=0; p.wvalid=1; p.wdata=data;
      while (!p.wready) tick();
      tick(); p.wvalid=0;
      while (!p.bvalid) tick();
      tick();
    end
  endtask
  task automatic pread(input [31:0] addr, output [31:0] data);
    begin
      p.araddr=addr; p.arvalid=1;
      while (!p.arready) tick();
      tick(); p.arvalid=0;
      while (!p.rvalid) tick();
      data=p.rdata; tick();
    end
  endtask
  reg [31:0] value;
  initial begin
    p.arvalid=0; p.awvalid=0; p.wvalid=0; p.rready=1; p.bready=1;
    p.awid=0; p.awlen=0; p.awsize=2; p.awburst=0; p.wlast=1; p.wstrb=15;
    p.arid=0; p.arlen=0; p.arsize=2; p.arburst=0;
    c.arvalid=0; c.awvalid=0; c.wvalid=0; c.bready=0; c.rready=1;
    c.awid=0; c.awlen=0; c.awsize=2; c.awburst=0; c.wlast=1; c.wstrb=15;
    repeat (3) tick(); reset=0;
    check({sip,tip}===2'b00,"CLINT interrupts inactive after reset");
    repeat (`MHZ*10) tick();
    $display("CLINT %0d MHz, cycles=%0d, mtime=%0d, divider=%0d",`MHZ,`MHZ*10,clint.mtime,clint.CLINT_LATENCY+1);
    check(clint.CLINT_LATENCY+1==`MHZ && clint.mtime===64'd10,"CLINT 1 MHz timebase");
    c.awaddr=32'he0001010; c.awvalid=1;
    while (!c.awready) tick();
    tick(); c.awvalid=0; c.wvalid=1; c.wdata=1;
    while (!c.wready) tick();
    tick(); c.wvalid=0;
    check(c.bvalid && sip,"CLINT MSIP write and initial BVALID");
    repeat (3) tick();
    check(c.bvalid===1'b1,"CLINT BVALID held during backpressure");
    c.bready=1; tick();
    pread(PRIORITY1,value);
    check(value===0,"PLIC priority 1 reads zero after reset");
    pwrite(PRIORITY1,3); pwrite(ENABLE,2); irq=2; tick();
    check(eip,"PLIC enabled level interrupt");
    pread(CLAIM,value);
    check(value===1 && !eip,"PLIC claim and suppress while in service");
    pwrite(CLAIM,1); tick();
    check(eip,"PLIC re-pend after complete with level high");
    irq=0;
    // Three completed writes above. Hold each valid until its own handshake.
    p.awaddr=PRIORITY1; p.awvalid=1;
    while (!p.awready) tick();
    tick(); p.awaddr=ENABLE;
    fork
      begin
        while (!p.awready) tick();
        tick(); p.awvalid=0;
      end
      begin
        tick(); p.wdata=4; p.wvalid=1;
        while (!p.wready) tick();
        tick(); p.wdata=0;
        repeat (12) begin
          if (p.wready && p.wvalid) begin tick(); p.wvalid=0; end
          else tick();
        end
      end
    join
    check(writes==5 && responses==5,"PLIC two consecutive AW yield two writes and responses");
    $display("FINDINGS %0d MHz: %0d",`MHZ,errors);
    if (errors) $fatal(1,"interrupt integration checks failed");
    $finish;
  end
  initial #100000 $fatal(1,"probe timeout");
endmodule
