`timescale 1ns/1ps
// Bus-level smoke test of the ECC synthesis cut, with the real SRAM behavioral models.
module joint_tb;
  bit clk, resetn;
  reg aw, w, ar;
  always #6.25 clk=!clk;
  reg [31:0] addr, data;
  wire awr,wr,br,arr,rr,last;
  wire [1:0] bresp,rresp;
  wire [31:0] result;
  wire [7:0] irq;
  DmaSubsystem dut(.clk(clk),.resetn(resetn),.requests(19'b0),.captureLost(8'b0),.irq(irq),
    .cpu_aw_valid(aw),.cpu_aw_ready(awr),.cpu_aw_payload_addr(addr),.cpu_aw_payload_size(3'd2),
    .cpu_aw_payload_len(8'd0),.cpu_aw_payload_burst(2'b01),.cpu_w_valid(w),.cpu_w_ready(wr),
    .cpu_w_payload_data(data),.cpu_w_payload_last(1'b1),.cpu_w_payload_strb(4'hf),
    .cpu_b_ready(1'b1),.cpu_b_valid(br),.cpu_b_payload_resp(bresp),.cpu_ar_valid(ar),.cpu_ar_ready(arr),
    .cpu_ar_payload_addr(addr),.cpu_ar_payload_size(3'd2),.cpu_ar_payload_len(8'd0),.cpu_ar_payload_burst(2'b01),
    .cpu_r_ready(1'b1),.cpu_r_valid(rr),.cpu_r_payload_last(last),.cpu_r_payload_data(result),.cpu_r_payload_resp(rresp),
    `include "idle-targets.svh"
  );
  task automatic put(input [31:0] a,v);
    addr=a; data=v; aw=1; w=1;
    fork
      begin do @(posedge clk); while(awr!==1); @(negedge clk); aw=0; end
      begin do @(posedge clk); while(wr!==1); @(negedge clk); w=0; end
    join
    do @(posedge clk); while(br!==1);
    if(bresp!==0) $fatal(1,"B resp %h",a);
    @(negedge clk);
  endtask
  task automatic get(input [31:0] a,v);
    addr=a; ar=1; do @(posedge clk); while(arr!==1); @(negedge clk); ar=0;
    do @(posedge clk); while(rr!==1);
    if(result!==v || rresp!==0 || last!==1) $fatal(1,"read %h got %h expected %h",a,result,v);
    @(negedge clk);
  endtask
  integer i;
  localparam DMA=32'h40002000, SRC=32'h10001fc0, DST=32'h10004fc0;
  initial begin
    aw=0; w=0; ar=0; addr=0; data=0; resetn=1; #1 resetn=0; repeat(5) @(negedge clk); resetn=1; repeat(2) @(negedge clk);
    for(i=0;i<16;i++) put(SRC+4*i,32'h12340000+i);
    put(DMA+'h48,SRC); put(DMA+'h4c,DST); put(DMA+'h44,16); put(DMA+'h40,'hacb);
    for(i=0;i<16;i++) get(SRC+4*i,32'h12340000+i);
    wait(irq[0]===1); @(negedge clk); get(DMA,3); get(DMA+'h44,0);
    for(i=0;i<16;i++) get(DST+4*i,32'h12340000+i);
    put(DMA+4,3); get(DMA,0);
    $display("PASS DMA subsystem: simultaneous CPU traffic, 16-word copy, bank endpoints, IRQ and W1C"); $finish;
  end
  initial #100000 $fatal(1,"joint simulation timeout");
endmodule
