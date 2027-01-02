  bit clk;
  logic resetn,aw,w,br,ar,rr;
  logic [31:0] wa,ra,wd;
  logic [3:0] mask;
  wire awr,wr,bv,arr,rv;
  wire [31:0] rd;
  wire [1:0] bresp,rresp;
  integer checks=0,order=0;
  reg [31:0] value;
  always #(500.0/`MHZ) clk=!clk;
  task automatic tick; @(posedge clk); #1; endtask
  task automatic eq(input [31:0] actual,expected,input string msg);
    if(actual!==expected || ^actual===1'bx) $fatal(1,"%s at %t got %h want %h addr=%h",msg,$time,actual,expected,ra);
    checks++;
  endtask
  task automatic reset;
    resetn=1; #1; resetn=0; aw=0;w=0;br=0;ar=0;rr=0;wa=0;ra=0;wd=0;mask=0; repeat(3) tick(); resetn=1; repeat(6) tick();
  endtask
  task automatic put(input integer offset,data,input [3:0] lanes=15);
    wa=offset;wd=data;mask=lanes;
    fork
      begin if(order%3==0) repeat(2) tick(); aw=1; do @(posedge clk); while(awr!==1'b1); #1; aw=0; end
      begin if(order%3==1) repeat(2) tick(); w=1; do @(posedge clk); while(wr!==1'b1); #1; w=0; end
    join
    order++; wait(bv); #1;
    repeat(2) begin eq({bv,bresp},4,"B response"); tick(); end
    br=1;tick();br=0;
  endtask
  task automatic read(input integer offset,output reg [31:0] data);
    ra=offset;ar=1;do @(posedge clk);while(arr!==1'b1);#1;ar=0;wait(rv);#1;data=rd;
    repeat(2) begin eq({rv,rresp},4,"R response");eq(rd,data,"R stable");tick();end
    rr=1;tick();rr=0;
  endtask
  task automatic get(input integer offset,expected);
    reg [31:0] v;read(offset,v);eq(v,expected,"readback");
  endtask
  initial #5000000 $fatal(1,"timeout AW=%b W=%b AR=%b",aw,w,ar);
`define AXI .clk(clk),.resetn(resetn),.axi_aw_valid(aw),.axi_aw_ready(awr),.axi_aw_payload_addr(wa),.axi_aw_payload_prot(3'b0), \
 .axi_w_valid(w),.axi_w_ready(wr),.axi_w_payload_data(wd),.axi_w_payload_strb(mask),.axi_b_valid(bv),.axi_b_ready(br),.axi_b_payload_resp(bresp), \
 .axi_ar_valid(ar),.axi_ar_ready(arr),.axi_ar_payload_addr(ra),.axi_ar_payload_prot(3'b0),.axi_r_valid(rv),.axi_r_ready(rr),.axi_r_payload_data(rd),.axi_r_payload_resp(rresp)
