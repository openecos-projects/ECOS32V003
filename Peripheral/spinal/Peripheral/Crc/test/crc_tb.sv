`timescale 1ns/1ps
module crc_tb;
  localparam BASE=32'h4000c000;
  bit clk,resetn,aw,w,br,ar,rr;
  bit [31:0] wa,ra,wd;
  bit [3:0] mask;
  wire awr,wr,bv,arr,rv;
  wire [31:0] rd;
  wire [1:0] bresp,rresp;
  reg [67:0] vector[0:2047];
  integer checks=0,order=0,i,mode;
  real halfPeriod;
  AxiLite4Crc dut(.clk(clk),.resetn(resetn),
    .axi_aw_valid(aw),.axi_aw_ready(awr),.axi_aw_payload_addr(wa),.axi_aw_payload_prot(3'b0),
    .axi_w_valid(w),.axi_w_ready(wr),.axi_w_payload_data(wd),.axi_w_payload_strb(mask),
    .axi_b_valid(bv),.axi_b_ready(br),.axi_b_payload_resp(bresp),
    .axi_ar_valid(ar),.axi_ar_ready(arr),.axi_ar_payload_addr(ra),.axi_ar_payload_prot(3'b0),
    .axi_r_valid(rv),.axi_r_ready(rr),.axi_r_payload_data(rd),.axi_r_payload_resp(rresp));
  task automatic tick;
    #(halfPeriod); clk=1; #(halfPeriod); clk=0; #0;
  endtask
  task automatic eq(input [31:0] actual,expected,input string message);
    if (actual!==expected || ^actual===1'bx) $fatal(1,"vector %0d %s got %h expected %h",i,message,actual,expected);
    checks++;
  endtask
  task automatic reset;
    resetn=0; #1; eq({bv,rv},0,"reset"); tick(); resetn=1; #1;
  endtask
  task automatic send(input integer offset,input [31:0] value,input [3:0] lanes);
    wa=BASE+offset; wd=value; mask=lanes; eq({awr,wr},3,"ready");
    case(order%3)
      0: begin aw=1; tick(); aw=0; wa=0; tick(); eq({awr,wr},1,"AW held"); w=1; tick(); w=0; end
      1: begin w=1; tick(); w=0; wd=0; mask=0; tick(); eq({awr,wr},2,"W held"); aw=1; tick(); aw=0; end
      2: begin aw=1; w=1; tick(); aw=0; w=0; end
    endcase
    order++; wd=0; mask=0; wa=0;
  endtask
  task automatic put(input integer offset,input [31:0] value,input [3:0] lanes=15,input [1:0] resp=0);
    integer waitCycles;
    send(offset,value,lanes); waitCycles=0;
    while(!bv && waitCycles<5) begin
      eq({awr,wr,arr},0,"no intermediate access"); tick(); waitCycles++;
    end
    repeat(3) begin eq({bv,bresp,awr,wr},{1'b1,resp,2'b00},"B stable"); tick(); end
    br=1; tick(); br=0;
  endtask
  task automatic get(input integer offset,input [31:0] value,input [1:0] resp=0);
    eq(arr,1,"AR ready"); ra=BASE+offset; ar=1; tick(); ar=0;
    repeat(3) begin eq({rv,rresp,arr},{1'b1,resp,1'b0},"R stable"); eq(rd,value,"data"); tick(); end
    rr=1; tick(); rr=0;
  endtask
  initial begin
    if(!$value$plusargs("half=%f",halfPeriod)) halfPeriod=5;
    $readmemh("crc.hex",vector);
    resetn=1; #1; reset(); get(0,0); get(4,0);
    get(1,0,2); get(8,0,2); get(4096,0,2);
    put(1,123,15,2); put(8,1,15,2); put(4,2,15,2); put(4,1,1,2); put(4,1,0); get(4,0);
    // Hold a read snapshot during another complete write, then read the new result.
    ra=BASE; ar=1; tick(); ar=0; put(0,32'h34333231); eq(rd,0,"stalled read"); eq(rv,1,"RVALID");
    rr=1; tick(); rr=0; get(0,32'h9be3e0a3);
    send(0,32'h38373635,15); tick(); reset(); get(0,0);
    aw=1; wa=BASE; tick(); aw=0; reset(); w=1; wd=7; mask=15; tick(); w=0; tick(); eq(bv,0,"old address"); reset();
    // AR is accepted only after all bytes commit, even with BREADY held low.
    send(0,32'h34333231,15); ar=1; ra=BASE;
    repeat(4) begin eq(arr,0,"atomic DR"); tick(); end
    eq({arr,bv},3,"commit"); tick(); ar=0; eq(rd,32'h9be3e0a3,"read after B");
    br=1; rr=1; tick(); br=0; rr=0;
    for(mode=0;mode<2;mode++) begin
      put(4,mode); get(4,mode); get(0,mode ? 32'hffffffff : 0);
      put(0,32'h34333231); put(0,32'h38373635); put(0,32'hffffff39,1);
      get(0,mode ? 32'h0376e6e7 : 32'hcbf43926);
      put(4,mode);
      for(i=mode*1024;i<(mode+1)*1024;i++) begin
        put(0,vector[i][67:36],vector[i][35:32]); get(0,vector[i][31:0]);
      end
    end
    $display("PASS CRC half=%0.2f checks=%0d vectors=2048",halfPeriod,checks); $finish;
  end
  initial #2000000 $fatal(1,"timeout");
endmodule
