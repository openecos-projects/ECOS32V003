`timescale 1ns/1ps
module wwdg_tb;
  localparam BASE=32'h4000a000, START=32'h57570001, FEED=32'h57570002;
  bit clk,resetn,aw,w,br,ar,rr;
  bit [31:0] wa,ra,wd;
  bit [3:0] mask;
  wire awr,wr,bv,arr,rv,irq,trip;
  wire [31:0] rd;
  wire [1:0] bresp,rresp;
  integer cycles=0,checks=0,order=0,i,n;
  real halfPeriod;
  AxiLite4Wwdg dut(.clk(clk),.resetn(resetn),.irq(irq),.trip(trip),
    .axi_aw_valid(aw),.axi_aw_ready(awr),.axi_aw_payload_addr(wa),.axi_aw_payload_prot(3'b0),
    .axi_w_valid(w),.axi_w_ready(wr),.axi_w_payload_data(wd),.axi_w_payload_strb(mask),
    .axi_b_valid(bv),.axi_b_ready(br),.axi_b_payload_resp(bresp),
    .axi_ar_valid(ar),.axi_ar_ready(arr),.axi_ar_payload_addr(ra),.axi_ar_payload_prot(3'b0),
    .axi_r_valid(rv),.axi_r_ready(rr),.axi_r_payload_data(rd),.axi_r_payload_resp(rresp));
  task automatic eq(input [31:0] got,expected,input string msg);
    if(got!==expected || ^got===1'bx) $fatal(1,"cycle=%d %s got=%h expected=%h",cycles,msg,got,expected);
    checks++;
  endtask
  task automatic tick(input bit fault=0);
    #(halfPeriod); eq(trip,fault,"trip"); clk=1; #(halfPeriod); clk=0; cycles++;
  endtask
  task automatic reset;
    resetn=0; #1; eq({irq,trip,rv,bv},0,"reset"); tick(); resetn=1; #1;
  endtask
  task automatic send(input integer offset,value,input [3:0] lanes=15);
    wa=BASE+offset; wd=value; mask=lanes; eq({awr,wr},3,"ready");
    case(order%3)
      0: begin aw=1; tick(); aw=0; tick(); w=1; tick(); w=0; end
      1: begin w=1; tick(); w=0; tick(); aw=1; tick(); aw=0; end
      2: begin aw=1; w=1; tick(); aw=0; w=0; end
    endcase
    order++;
  endtask
  task automatic put(input integer offset,value,input [1:0] resp=0,input [3:0] lanes=15);
    send(offset,value,lanes); tick();
    repeat(2) begin eq({bv,bresp,awr,wr},{1'b1,resp,2'b00},"B stable"); tick(); end
    br=1; tick(); br=0;
  endtask
  task automatic get(input integer offset,value,input [1:0] resp=0);
    ar=1; ra=BASE+offset; tick(); ar=0;
    repeat(3) begin eq({rv,rresp,arr},{1'b1,resp,1'b0},"R stable"); eq(rd,value,"read"); tick(); end
    rr=1; tick(); rr=0;
  endtask
  // Return on the start commit edge, leaving B stalled.
  task automatic arm(input integer configWord);
    put(4,configWord); send(0,START); tick(); eq({bv,bresp},4,"start");
  endtask
  task automatic refresh_at(input integer edgeNo,input bit fault);
    br=1; tick(); br=0;
    repeat(edgeNo-3) tick();
    order=2; send(0,FEED); tick(fault);
  endtask
  initial begin
    if(!$value$plusargs("half=%f",halfPeriod)) halfPeriod=5;
    resetn=1; #1; reset();
    get(0,32'h57440100); get(4,32'h2fff0fff); get(8,0); get(12,0);
    get(16,0,2); get(4096,0,2); get(1,0,2);
    put(0,FEED,2); put(0,START,2,1); put(0,START,0,0); put(0,123,2);
    put(4,0,2); put(4,32'h00020001,2); put(4,32'h80010001,2);
    put(8,32'h10003); put(4,32'h00010003); put(0,START,2); get(12,0);
    put(8,32'h10002); arm(32'h00020004);
    ar=1; ra=BASE+12; tick(); ar=0;
    repeat(30) tick(); eq(irq,0,"before threshold"); tick(); eq(irq,1,"warning");
    repeat(31) tick(); eq(rd,32'h00040001,"frozen snapshot"); eq({rv,bv},3,"both responses stalled");
    tick(1); reset();
    arm(32'h00020004); refresh_at(32,1); reset(); // count was 3 before tick
    arm(32'h00020004); refresh_at(33,0); repeat(63) tick(); tick(1); reset();
    arm(32'h00020004); refresh_at(63,0); repeat(63) tick(); tick(1); reset();
    arm(32'h00020004); refresh_at(64,1); reset(); // deadline wins
    put(8,32'h10007); arm(32'h00080008); br=1; tick(); br=0;
    repeat(15) tick(); eq(irq,1,"IRQ"); put(12,2); eq(irq,0,"W1C");
    put(4,32'h00010001,2); put(8,0,2); put(0,START,2); put(0,FEED,2,3);
    get(4,32'h00080008); get(8,32'h10007); put(0,FEED); eq(irq,0,"refresh");
    repeat(13) tick(); eq(irq,1,"rearmed"); reset();
    aw=1; wa=BASE; tick(); aw=0; reset(); w=1; wd=START; tick(); w=0; tick(); eq(bv,0,"aborted AW"); reset();
    for(i=0;i<4;i++) begin
      arm((i<<28)|32'h00010001); n=16<<(4*i);
      repeat(n-1) tick(); tick(1); reset();
    end
    $display("PASS WWDG half=%0.2f checks=%0d cycles=%0d",halfPeriod,checks,cycles); $finish;
  end
endmodule
