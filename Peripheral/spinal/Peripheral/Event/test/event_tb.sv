`timescale 1ns/1ps
module event_tb;
  localparam BASE=32'h4000d000;
  bit clk,resetn,aw,w,br,ar,rr;
  bit [31:0] wa,ra,wd;
  bit [3:0] mask;
  bit [15:0] rise,fall;
  bit [1:0] trgo,pulseMode;
  wire [4:0] events;
  wire awr,wr,bv,arr,rv;
  wire [31:0] rd;
  wire [1:0] bresp,rresp;
  integer checks=0,order=0,i,j;
  real halfPeriod;
  AxiLite4Event dut(.clk(clk),.resetn(resetn),.rise(rise),.fall(fall),.trgo(trgo),.pulseMode(pulseMode),.events(events),
    .axi_aw_valid(aw),.axi_aw_ready(awr),.axi_aw_payload_addr(wa),.axi_aw_payload_prot(3'b0),
    .axi_w_valid(w),.axi_w_ready(wr),.axi_w_payload_data(wd),.axi_w_payload_strb(mask),
    .axi_b_valid(bv),.axi_b_ready(br),.axi_b_payload_resp(bresp),
    .axi_ar_valid(ar),.axi_ar_ready(arr),.axi_ar_payload_addr(ra),.axi_ar_payload_prot(3'b0),
    .axi_r_valid(rv),.axi_r_ready(rr),.axi_r_payload_data(rd),.axi_r_payload_resp(rresp));
  task automatic eq(input [31:0] actual,expected,input string message);
    if(actual!==expected || ^actual===1'bx) $fatal(1,"source=%d sink=%d %s got=%h expected=%h",i,j,message,actual,expected);
    checks++;
  endtask
  task automatic tick(input [4:0] expected=0);
    #(halfPeriod); clk=1; #(halfPeriod); clk=0; #0;
    eq(events,expected,"registered events");
  endtask
  task automatic send(input integer offset,value,input [3:0] lanes=15);
    wa=BASE+offset; wd=value; mask=lanes; eq({awr,wr},3,"ready");
    case(order%3)
      0: begin aw=1; tick(); aw=0; wa=0; tick(); eq({awr,wr},1,"address"); w=1; tick(); w=0; end
      1: begin w=1; tick(); w=0; wd=0; mask=0; tick(); eq({awr,wr},2,"data"); aw=1; tick(); aw=0; end
      2: begin aw=1; w=1; tick(); aw=0; w=0; end
    endcase
    order++; wd=0; mask=0; wa=0;
  endtask
  task automatic ack(input [1:0] resp=0);
    repeat(3) begin eq({bv,bresp,awr,wr},{1'b1,resp,2'b00},"B stable"); tick(); end
    br=1; tick(); br=0;
  endtask
  task automatic put(input integer offset,value,input [1:0] resp=0,input [3:0] lanes=15,input [4:0] expected=0);
    send(offset,value,lanes); tick(expected); ack(resp);
  endtask
  task automatic get(input integer offset,value,input [1:0] resp=0);
    eq(arr,1,"AR ready"); ra=BASE+offset; ar=1; tick(); ar=0;
    repeat(3) begin eq({rv,rresp,arr},{1'b1,resp,1'b0},"R stable"); eq(rd,value,"data"); tick(); end
    rr=1; tick(); rr=0;
  endtask
  initial begin
    if(!$value$plusargs("half=%f",halfPeriod)) halfPeriod=5;
    resetn=1; #1 resetn=0; tick(); resetn=1; #1;
    get(40,32'h45560100); get(32,0); get(36,0); get(20,0,2); get(4096,0,2);
    put(0,36,2); put(0,1,2,1); put(0,1,0,0); put(1,1,2); put(40,0,2); put(36,32,2);
    rise='1; fall='1; trgo=3; tick(); rise=0; fall=0; trgo=0; tick(); get(32,0);
    for(j=0;j<5;j++) begin
      for(i=1;i<=35;i++) begin
        put(4*j,i); get(4*j,i);
        if(i==35) put(36,31,0,15,1<<j);
        else begin
          if(i<=16) rise[i-1]=1;
          else if(i<=32) fall[i-17]=1;
          else trgo[i-33]=1;
          #1; eq(events,0,"no combinational path"); tick(1<<j);
          rise=0; fall=0; trgo=0; tick();
        end
        get(32,1<<j); put(32,31); get(32,0);
      end
      put(4*j,0);
    end
    for(j=0;j<5;j++) put(j*4,33);
    trgo=1; tick(31); repeat(5) tick(); trgo=0; tick();
    pulseMode=1; trgo=1; repeat(8) tick(31); trgo=0; tick();
    send(32,31); trgo=1; tick(31); trgo=0; ack(); get(32,31);
    put(32,31); ar=1; ra=BASE+32; tick(); ar=0; trgo=1; tick(31); trgo=0;
    eq(rd,0,"stalled read snapshot"); rr=1; tick(); rr=0; get(32,31);
    send(0,0); trgo=1; tick(31); tick(30); trgo=0; resetn=0; #1;
    eq({events,rv,bv},0,"reset"); tick(); resetn=1; #1; get(32,0);
    for(j=0;j<5;j++) get(4*j,0);
    // Mix adjacent pulses with held levels and simultaneous GPIO edges.
    put(0,1);put(4,32);put(8,33);put(12,34);put(16,1);
    begin : concurrent
      bit [31:0] seed;
      bit [1:0] prev;
      bit [4:0] hits;
      seed='h39ba01ce;prev=0;hits=0;
      for(i=0;i<2048;i++) begin
        seed={seed[30:0],seed[31]^seed[21]^seed[1]^seed[0]};
        rise=seed[15:0];fall=seed[31:16];trgo=seed[9:8];pulseMode=seed[13:12];
        hits={rise[0],trgo & (~prev|pulseMode),fall[15],rise[0]};
        tick(hits);prev=trgo;
      end
      rise=0;fall=0;trgo=0;tick();get(32,31);put(32,31);get(32,0);
    end
    $display("PASS Event Matrix half=%0.2f checks=%0d routes=175",halfPeriod,checks); $finish;
  end
  initial #500000 $fatal(1,"timeout");
endmodule
