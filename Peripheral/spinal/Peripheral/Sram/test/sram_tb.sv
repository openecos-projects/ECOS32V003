`timescale 1ns/1ps
// Exercise the production AXI wrapper and vendor synchronous single-port model.
module sram_tb;
  localparam BASE=`BASE, WORDS=`WORDS;
  bit clk,resetn,aw,w,ar,br,rr;
  bit [31:0] wa,ra,wd;
  bit [3:0] mask;
  bit [2:0] size=2;
  wire awr,wr,arr,bv,rv,last,rid,bid;
  wire [31:0] rd;
  wire [1:0] rp,bp;
  `DUT dut(.clk(clk),.systemResetn(resetn),
    .axi_aw_valid(aw),.axi_aw_ready(awr),.axi_aw_payload_addr(wa),.axi_aw_payload_len(8'b0),
    .axi_aw_payload_id(1'b1),.axi_aw_payload_size(size),.axi_aw_payload_burst(2'b01),
    .axi_w_valid(w),.axi_w_ready(wr),.axi_w_payload_data(wd),.axi_w_payload_strb(mask),.axi_w_payload_last(1'b1),
    .axi_b_valid(bv),.axi_b_ready(br),.axi_b_payload_resp(bp),.axi_b_payload_id(bid),
    .axi_ar_valid(ar),.axi_ar_ready(arr),.axi_ar_payload_addr(ra),.axi_ar_payload_len(8'b0),
    .axi_ar_payload_id(1'b1),.axi_ar_payload_size(3'd2),.axi_ar_payload_burst(2'b01),
    .axi_r_valid(rv),.axi_r_ready(rr),.axi_r_payload_resp(rp),.axi_r_payload_id(rid),.axi_r_payload_data(rd),.axi_r_payload_last(last));
  always #(500.0/`MHZ) clk=!clk;
  integer checks=0;
  task automatic cycle; @(posedge clk);#1;endtask
  task automatic reset;
    resetn=0;repeat(3) cycle();resetn=1;repeat(4) cycle();
    if(rv!==0 || bv!==0) $fatal(1,"stale response");
  endtask
  task automatic store(input integer address,data,lanes,input integer width=2,input bit bad=0);
    wa=address;wd=data;mask=lanes;size=width;
    fork
      begin aw=1;do @(posedge clk);while(awr!==1);#1;aw=0;end
      begin w=1;do @(posedge clk);while(wr!==1);#1;w=0;end
    join
    wait(bv);#1;
    repeat(3) begin if({bv,bid,bp}!=={2'b11,bad,bad}) $fatal(1,"B %h",address);cycle();end
    br=1;cycle();br=0;
  endtask
  task automatic issue(input integer address);
    ra=address;ar=1;do @(posedge clk);while(arr!==1);#1;ar=0;
  endtask
  task automatic consume(input integer expected,input bit bad=0);
    wait(rv);#1;
    repeat(3) begin
      if({rv,rid,last,rp,rd}!=={3'b111,bad,bad,expected}) $fatal(1,"R %h: %h expected %h resp %b",ra,rd,expected,rp);
      checks++;cycle();
    end
    rr=1;cycle();rr=0;
  endtask
  integer a,refword,patch;
  initial begin
    resetn=1;#1;reset();
    // Never rely on the power-on contents. Write the whole macro first.
    for(integer i=0;i<WORDS;i++) store(BASE+4*i,32'ha5c35a00^i,15);
    for(integer i=WORDS-1;i>=0;i--) begin issue(BASE+4*i);consume(32'ha5c35a00^i);end
    for(integer k=0;k<4;k++) begin
      a=BASE+4*(k==0?0:k==1?WORDS-1:k==2?1023:1024);
      refword='hdeadbeef;store(a,refword,15);
      for(integer m=0;m<16;m++) begin
        patch=$urandom;store(a,patch,m);
        for(integer j=0;j<4;j++) if(m[j]) refword[j*8+:8]=patch[j*8+:8];
        issue(a);consume(refword);
      end
      for(integer j=0;j<4;j++) store(a+j,'h76543210,1<<j,0);
      issue(a);consume('h76543210);
      store(a+2,'hface0000,12,1);store(a,'h0123,3,1);issue(a);consume('hface0123);
      // A completed read must keep the old value as writes continue under R backpressure.
      issue(a);wait(rv);store(a,123,15);consume('hface0123);issue(a);consume(123);
      issue(a);wait(rv);reset();issue(a);consume(123);
    end
    store(BASE-4,-1,15,2,1);store(BASE+WORDS*4,-1,15,2,1);
    issue(BASE-4);consume(0,1);issue(BASE+WORDS*4);consume(0,1);
    issue(BASE);consume(123);issue(BASE+WORDS*4-4);consume(123);
    // Write turn is clear after reset. Simultaneous access grants the read
    // first. After that read, the next conflict must prefer the writer.
    reset();
    fork issue(BASE);store(BASE,32'h1234abcd,15);join
    consume(123);issue(BASE);consume(32'h1234abcd);
    fork issue(BASE);store(BASE,123,15);join
    consume(123);issue(BASE);consume(123);
    // Reset with a pending B response after the synchronous write executed.
    wa=BASE+8;wd=32'h843278ef;mask=15;aw=1;w=1;
    fork
      begin do @(posedge clk);while(awr!==1);#1;aw=0;end
      begin do @(posedge clk);while(wr!==1);#1;w=0;end
    join
    wait(bv);repeat(3) cycle();reset();issue(BASE+8);consume(32'h843278ef);
    // Saturate all three response slots with RAM, hole, RAM and hold them through a write.
    issue(BASE);issue(BASE+WORDS*4);issue(BASE+4);repeat(6) cycle();
    if(arr!==0) $fatal(1,"read credits");store(BASE+4,456,15);
    consume(123);consume(0,1);consume('ha5c35a01);issue(BASE+4);consume(456);
    $display("PASS SRAM %0d MHz words=%0d checks=%0d masks, alias guard, reset, queue and old-data hold",`MHZ,WORDS,checks);$finish;
  end
  initial #5000000 $fatal(1,"timeout");
endmodule
