// Second initiator for the verification top. All INCR bursts are contained in 4 KiB pages.
reg dma_aw_valid, dma_w_valid, dma_b_ready, dma_ar_valid, dma_r_ready, dma_w_payload_last;
bit [31:0] dma_aw_payload_addr, dma_ar_payload_addr, dma_w_payload_data;
bit [7:0] dma_aw_payload_len, dma_ar_payload_len;
bit [3:0] dma_w_payload_strb;
wire [2:0] dma_aw_payload_size=2, dma_ar_payload_size=2;
wire [1:0] dma_aw_payload_burst=1, dma_ar_payload_burst=1;
wire dma_aw_ready, dma_w_ready, dma_b_valid, dma_ar_ready, dma_r_valid, dma_r_payload_last;
wire [1:0] dma_b_payload_resp, dma_r_payload_resp;
wire [31:0] dma_r_payload_data;
localparam [31:0] RAM=32'h10000000;
integer concurrentPairs=0;
bit sweep, backgroundDone;

// Commands start and finish on falling edges. AW and W may complete in either order.
task automatic store(input [31:0] addr, input integer beats, input [31:0] data,
                     input [3:0] strb, input [1:0] resp);
  integer i;
  begin
    fork
      begin
        dma_aw_payload_addr=addr; dma_aw_payload_len=beats-1; dma_aw_valid=1;
        do @(posedge clk); while(!dma_aw_ready);
        @(negedge clk); dma_aw_valid=0;
      end
      begin
        if(addr[2]) repeat(2) @(negedge clk);
        for(i=0;i<beats;i++) begin
          dma_w_payload_data=data+4*i; dma_w_payload_strb=strb; dma_w_payload_last=i==beats-1; dma_w_valid=1;
          do @(posedge clk); while(!dma_w_ready);
          @(negedge clk); dma_w_valid=0;
        end
      end
    join
    repeat(2) @(negedge clk); dma_b_ready=1;
    do @(posedge clk); while(!dma_b_valid);
    if(dma_b_payload_resp!==resp) $fatal(1,"B %h resp=%b",addr,dma_b_payload_resp);
    @(negedge clk); dma_b_ready=0;
  end
endtask

task automatic load(input [31:0] addr, input integer beats, input [31:0] data, input [1:0] resp);
  integer i;
  begin
    dma_ar_payload_addr=addr; dma_ar_payload_len=beats-1; dma_ar_valid=1;
    do @(posedge clk); while(!dma_ar_ready);
    @(negedge clk); dma_ar_valid=0;
    for(i=0;i<beats;i++) begin
      if(i%7==0) repeat(3) @(negedge clk);
      dma_r_ready=1;
      do @(posedge clk); while(!dma_r_valid);
      if(dma_r_payload_resp!==resp || dma_r_payload_last!==(i==beats-1) ||
         (resp==0 && dma_r_payload_data!==data+4*i))
        $fatal(1,"R %h beat=%d got=%h resp=%b expected=%h",addr,i,dma_r_payload_data,dma_r_payload_resp,data+4*i);
      @(negedge clk); dma_r_ready=0;
    end
  end
endtask

// While the CPU runs from Flash, alternate banks without touching its mailbox or test words.
initial begin : background
  reg [31:0] a;
  dma_aw_valid=0; dma_w_valid=0; dma_ar_valid=0; dma_b_ready=0; dma_r_ready=0;
  @(negedge resetn); @(posedge resetn); wait(dut.rcc_systemResetn===1); @(negedge clk);
  while(!sweep) begin
    a=RAM+(concurrentPairs[0] ? 'h3000 : 'h1000);
    store(a,8,concurrentPairs,15,0);
    load(a,8,concurrentPairs,0);
    concurrentPairs++;
  end
  backgroundDone=1;
end

task automatic verify_memory;
  integer off;
  begin
    sweep=1;
    wait(backgroundDone); @(negedge clk);
    if(concurrentPairs<10) $fatal(1,"no concurrent traffic");
    // Cross-initiator visibility of the CPU's bank probes and XIP reset vector.
    load(RAM+'h1ffc,1,'h11223344,0); load(RAM+'h2000,1,'h55667788,0);
    load(RAM+'h4ffc,1,'haabbccdd,0); load('h20000000,1,rom[0],0);
    // The firmware is now parked in a jump loop. Its mailbox may now be overwritten.
    for(off=0;off<'h5000;off+=64) store(RAM+off,16,'ha5a50000+off,15,0);
    if(dut.fabric.sram0.ram.mem[0] !== 'ha5a50000 || dut.fabric.sram0.ram.mem[2047] !== 'ha5a51ffc ||
       dut.fabric.sram1.ram.mem[0] !== 'ha5a52000 || dut.fabric.sram1.ram.mem[3071] !== 'ha5a54ffc)
      $fatal(1,"macro-local first or last word incorrect");
    for(off=0;off<'h5000;off+=64) load(RAM+off,16,'ha5a50000+off,0);
    store(RAM+'h1ffc,1,'hffffffff,5,0); load(RAM+'h1ffc,1,'ha5ff1fff,0);
    store(RAM+'h2000,1,'hffffffff,10,0); load(RAM+'h2000,1,'hffa5ff00,0);
    store(RAM+'h5000,1,0,15,3); load(RAM+'h5000,1,0,3);
    store(RAM+'h6000,1,0,15,3); load(RAM+'h6000,1,0,3);
    load(RAM+'h2000,1,'hffa5ff00,0);
    load(RAM-4,1,0,3); load('h40002000,1,0,3);
    load(RAM,1,'ha5a50000,0); load(RAM+'h4ffc,1,'ha5a54ffc,0);
    load('h40007000,1,0,0);load('h40007014,1,0,2);
    load('h4000b008,1,4095,0);store('h4000b008,1,1,15,2);
    load('h40017000,1,'h534f4345,0);store('h40017000,1,-1,15,2);
    load('h40017028,1,0,0);load('h40017034,1,7,0);load('h40017038,1,32768,0);load('h4001703c,1,0,2);
    // Locked BKP writes are ignored. RTC commands require DBP and report SLVERR.
    store('h40015004,1,'hcafe,15,0);load('h40015004,1,0,0);
    store('h40014000,1,1,15,2);store('h40016000,1,1,1,2);
    load('h40014ffc,1,0,2);load('h40015ffc,1,0,2);load('h40016ffc,1,0,2);
    store('h40010000,1,'h01020304,15,0);load('h40010000,1,'h01020304,0);
    store('h40010000,1,0,15,0);
    load('h40010014,1,0,2);store('h40010014,1,0,15,2);
    for(off=1;off<=3;off++) begin
      load('h40009000+65536*off,1,0,3);store('h40009000+65536*off,1,0,15,3);
      load('h4000fff0+65536*off,4,0,3);store('h4000fff0+65536*off,4,0,15,3);
    end
    load('h40040000,1,0,3);store('h40040000,1,0,15,3);
    load('h40009000,1,255,0);
    $display("PASS 256 KiB MMIO high page, no RCC alias, final burst and first outside word");
    load('h30000000,16,0,3); store('h30000000,16,0,15,3);
    load('h307ffffc,1,0,3); store('h307ffffc,1,0,15,3);
    $display("PASS reserved PSRAM window: DECERR on first burst and last word");
    store('h20000100,2,'h11223344,15,2); // XIP is read-only
    store('h4000e000,1,'h46534c48,15,2); // locked in Flash mode
    load('he1200004,1,0,3); store('he1200004,1,6,15,3);
    load('he0001000,1,0,3); store('he0001010,1,1,15,3);
    load('h40008054,1,0,2);
    // Holes in implemented factory-backed peripherals must return SLVERR.
    // Check both channels, long response stalls and the next legal access.
    for(off=0;off<7;off++) if(off!=2) begin
      store('h40000ff0+4096*off,4,32'hdeadbeef,15,2);
      load('h40000ff0+4096*off,4,0,2);
    end
    load('h40004044,1,0,2);store('h40004044,1,-1,15,2);
    load('h40006018,1,0,2);store('h40006018,1,-1,15,2);
    load('h400030a0,1,0,2);load('h4000328c,1,0,2);load('h40003518,1,0,2);
    store('h40004034,4,'h12340000,15,0);load('h40004034,4,'h12340000,0);
    store('h40004040,2,55,15,2);load('h40004040,1,55,0);
    store('h40004040,1,0,0,0);load('h40004040,1,55,0);
    $display("PASS MMIO holes, mixed legal/error burst, strobes and response drain");
    store('h40008024,1,'h12345678,15,0); load('h40008024,1,'h12345678,0);
    // Keep the ATIM read response stalled while the independent write channel
    // requests a gate and a reset. No disappearing response or spurious reset.
    dma_ar_payload_addr='h40008024; dma_ar_payload_len=0; dma_ar_valid=1;
    do @(posedge clk); while(!dma_ar_ready);
    @(negedge clk); dma_ar_valid=0; wait(dma_r_valid===1); @(negedge clk);
    store('h40009008,1,128,15,0);
    store('h4000900c,1,128,15,0);
    if(!dma_r_valid || dma_r_payload_data!=='h12345678 || !dut.rcc_running[7])
      $fatal(1,"RCC violated pending ATIM read");
    dma_r_ready=1; @(negedge clk); dma_r_ready=0;
    repeat(4) @(negedge clk);
    load('h40009010,1,128,0); load('h40009024,1,127,0);
    load('h40008024,1,'h12345678,0);
    store('h4000900c,1,128,15,0);
    load('h40008024,1,0,0);
    $display("PASS RCC protected outstanding AXI read, rejected reset and gated wake");
    $display("PASS dual host: %0d concurrent burst pairs, 5120 words, strobes, holes, SLVERR",concurrentPairs);
  end
endtask
