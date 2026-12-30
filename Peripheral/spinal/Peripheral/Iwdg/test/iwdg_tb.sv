`timescale 1ns/1ps
module iwdg_tb;
  localparam BASE=32'h4000b000, START='hcccc, FEED='haaaa, UNLOCK='h5555;
  bit clk,lsi,cold,warm,halt,aw,w,br,ar,rr;
  bit [31:0] wa,ra,wd;
  bit [3:0] mask;
  wire awr,wr,bv,arr,rv,trip,active;
  wire resetn=warm && !trip;
  wire [31:0] rd;
  wire [1:0] bresp,rresp;
  integer checks=0,order=0,i,trips=0,edges=0,saved;
  real halfPeriod;
  AxiLite4Iwdg dut(.clk(clk),.resetn(resetn),.lsi(lsi),.coldResetn(cold),.trip(trip),.active(active),
    .axi_aw_valid(aw),.axi_aw_ready(awr),.axi_aw_payload_addr(wa),.axi_aw_payload_prot(3'b0),
    .axi_w_valid(w),.axi_w_ready(wr),.axi_w_payload_data(wd),.axi_w_payload_strb(mask),
    .axi_b_valid(bv),.axi_b_ready(br),.axi_b_payload_resp(bresp),
    .axi_ar_valid(ar),.axi_ar_ready(arr),.axi_ar_payload_addr(ra),.axi_ar_payload_prot(3'b0),
    .axi_r_valid(rv),.axi_r_ready(rr),.axi_r_payload_data(rd),.axi_r_payload_resp(rresp));
  initial begin
    if(!$value$plusargs("half=%f",halfPeriod)) halfPeriod=5;
    forever begin wait(!halt); #(halfPeriod); if(!halt) clk=!clk; end
  end
  bit lostLsi;
  initial begin #137; forever begin #12500; if(!lostLsi) lsi=!lsi; end end
  always @(posedge trip) trips++;
  always @(posedge clk) edges++;
  initial begin repeat(270) #100000000; $fatal(1,"timeout"); end
  task automatic eq(input [31:0] got,expected,input string msg);
    if(got!==expected || ^got===1'bx) $fatal(1,"%t %s got=%h expected=%h",$time,msg,got,expected);
    checks++;
  endtask
  task automatic slow(input integer n);
    repeat(n) begin @(posedge lsi); #1; end
  endtask
  task automatic put(input integer off,value,input [1:0] resp=0,input [3:0] lanes=15);
    @(negedge clk); wa=BASE+off; wd=value; mask=lanes; eq({awr,wr},3,"ready");
    case(order%3)
      0: begin aw=1; @(negedge clk); aw=0; @(negedge clk); w=1; end
      1: begin w=1; @(negedge clk); w=0; @(negedge clk); aw=1; end
      2: begin aw=1; w=1; end
    endcase
    order++; @(negedge clk); aw=0; w=0;
    while(!bv) @(negedge clk);
    repeat(2) begin eq({bv,bresp,awr,wr},{1'b1,resp,2'b00},"B stable"); @(negedge clk); end
    br=1; @(negedge clk); br=0;
  endtask
  task automatic get(input integer off,value,input [1:0] resp=0);
    @(negedge clk); ar=1; ra=BASE+off; @(negedge clk); ar=0;
    repeat(3) begin eq({rv,rresp,arr},{1'b1,resp,1'b0},"R stable"); eq(rd,value,"read"); @(negedge clk); end
    rr=1; @(negedge clk); rr=0;
  endtask
  task automatic arm(input integer pr,rlr);
    put(0,UNLOCK); put(4,pr); put(8,rlr); put(0,START); get(12,1);
    @(posedge active); #1; eq(trip,0,"start");
  endtask
  task automatic expire(input integer ticks);
    slow(ticks-1); eq({active,trip},2,"before deadline");
    slow(1); eq({active,trip,resetn},2,"async trip");
    slow(1); eq({active,trip,resetn},1,"release");
  endtask
  initial begin
    cold=1; warm=1; #2; cold=0; warm=0; #47; cold=1; warm=1; slow(3);
    get(0,0); get(4,0); get(8,4095); get(12,0);
    get(16,0,2); get(4096,0,2); get(1,0,2);
    put(4,3,2); put(8,1,2); put(0,START,2,3); put(0,START,0,0);
    put(0,123,2); put(12,0,2); put(16,START,2); put(0,UNLOCK); get(12,4);
    put(4,7,2); put(8,4096,2); put(0,0); put(8,0,2);
    put(0,FEED); slow(4); get(12,0);
    for(i=0;i<=6;i++) begin
      arm(i,0); @(negedge clk); halt=1; saved=edges;
      expire(4<<i); eq(edges,saved,"sys stopped"); halt=0;
      repeat(5) @(negedge clk); get(12,0); get(4,i); get(8,0);
    end
    // Two back-to-back feeds, followed by warm reset while the second is pending.
    arm(0,3); slow(11); put(0,FEED); put(0,FEED); get(12,3);
    warm=0; slow(5); eq({active,trip},2,"warm reset"); warm=1;
    get(12,2); put(8,1,2); put(0,START); // repeated start cannot refresh
    expire(14);
    // Atomic shadow update takes effect at feed, even if sys then stops.
    arm(0,2); put(0,UNLOCK); put(4,1); put(8,1); slow(8); put(0,FEED);
    halt=1; slow(3); expire(16); halt=0;
    repeat(6) @(negedge clk); get(12,0);
    // Feed consumed on the deadline wins. The next interval must be complete.
    arm(0,0); slow(1); put(0,FEED); slow(3); expire(4);
    arm(6,4095); @(negedge clk); halt=1; expire(1048576); halt=0;
    repeat(6) @(negedge clk); get(12,0);
    arm(6,4095); slow(9); put(0,UNLOCK); halt=1;
    cold=0; #1; eq({active,trip},0,"cold clear");
    slow(1); cold=1; slow(6); halt=0; repeat(4) @(negedge clk);
    get(4,0); get(8,4095); get(12,0);
    @(negedge lsi);lostLsi=1;put(0,START);saved=edges;
    put(0,FEED,2);get(12,1);
    if(edges-saved < (500000/halfPeriod) || edges-saved > (500000/halfPeriod)+30) $fatal(1,"LSI watchdog write timeout");
    lostLsi=0;slow(4);get(12,2);
    eq(trips,11,"trip count");
    $display("PASS IWDG half=%0.2f checks=%0d trips=%0d",halfPeriod,checks,trips); $finish;
  end
endmodule
