`timescale 1ns/1ps
module usb_tb;
  real halfPeriod;
  reg clk=0, resetn=0, rst=0;
  initial begin
    if (!$value$plusargs("half=%f",halfPeriod)) halfPeriod=5;
    forever #(halfPeriod) clk=~clk;
  end
  initial #2000000 $fatal(1,"watchdog");
  localparam BASE=32'h40032000;
  reg [1:0] aw=0,w=0,ar=0,br=0,rr=0;
  reg [31:0] addr,wd;
  reg [3:0] lanes=15;
  wire [1:0] awr,wr,arr,b,r,irq,busy,v;
  wire [31:0] rd[0:1];
  wire [1:0] resp[0:1],bresp[0:1];
  wire [7:0] tx[0:1];
  integer cycle=0;
  always @(posedge clk) cycle<=cycle+1;
  reg link=1, manual=0, valid=0, bad=0, freeze=0, dropAck=0;
  reg [7:0] octet;
  wire ready=!freeze && cycle%4!=1;
  for(genvar g=0;g<2;g=g+1) begin : pair
    localparam integer k=g;
    wire receivePeer=link && v[1-k] && !(dropAck && k==0);
    AxiLite4Usb dut(.clk(clk),.resetn(resetn),.busReset(rst),
      .axi_aw_payload_addr(addr),.axi_aw_payload_prot(3'b0),.axi_aw_valid(aw[k]),.axi_aw_ready(awr[k]),
      .axi_w_payload_data(wd),.axi_w_payload_strb(lanes),.axi_w_valid(w[k]),.axi_w_ready(wr[k]),
      .axi_b_valid(b[k]),.axi_b_ready(br[k]),.axi_b_payload_resp(bresp[k]),
      .axi_ar_payload_addr(addr),.axi_ar_payload_prot(3'b0),.axi_ar_valid(ar[k]),.axi_ar_ready(arr[k]),
      .axi_r_valid(r[k]),.axi_r_ready(rr[k]),.axi_r_payload_data(rd[k]),.axi_r_payload_resp(resp[k]),
      .irq(irq[k]),.busy(busy[k]),.txValid(v[k]),.txData(tx[k]),.txReady(ready),
      .rxActive(receivePeer || (manual && k==0)),.rxValid((receivePeer && ready)||(valid && k==0)),
      .rxError(bad && k==0),.rxData(link ? tx[1-k] : octet));
    reg stalled=0;
    reg [7:0] held;
    always @(posedge clk) begin
      if(stalled && !rst && (!v[k] || held!==tx[k])) $fatal(1,"unstable TX");
      stalled<=v[k] && !ready; held<=tx[k];
    end
  end
  reg [7:0] stream[0:255];
  integer n=0;
  always @(posedge clk) if(v[0] && ready) begin stream[n]=tx[0]; n=n+1; end
  task automatic put(input integer k,off,input [31:0] value,input [1:0] expectedResp=0);
    begin
      @(negedge clk); addr=BASE+off; wd=value;
      if(cycle%2) begin w[k]=1; @(negedge clk); w[k]=0; aw[k]=1; end
      else begin aw[k]=1; @(negedge clk); aw[k]=0; w[k]=1; end
      @(negedge clk); aw=0; w=0;
      while(!b[k]) @(negedge clk);
      if(bresp[k]!==expectedResp) $fatal(1,"write %h",off);
      br[k]=1; @(negedge clk); br=0;
    end
  endtask
  task automatic check(input integer k,off,input [31:0] expected,mask);
    begin
      @(negedge clk); addr=BASE+off; ar[k]=1;
      @(negedge clk); ar=0;
      repeat(2) @(negedge clk);
      if(r[k]!==1 || resp[k]!==0 || (rd[k]&mask)!==expected)
        $fatal(1,"port%0d reg%h = %h want %h mask %h at %t",k,off,rd[k],expected,mask,$time);
      rr[k]=1; @(negedge clk); rr=0;
    end
  endtask
  task automatic clearEvents;
    begin put(0,20,2047); put(1,20,2047); if(irq!==0) $fatal(1,"irq clear"); end
  endtask
  task automatic runCmd(input integer cmd,hostEvent,devEvent);
    begin
      clearEvents(); n=0; put(0,12,cmd);
      repeat(3) @(negedge clk);
      while(|busy) @(negedge clk);
      check(0,20,hostEvent,'1); check(1,20,devEvent,'1);
      if(irq!=={devEvent!=0,hostEvent!=0}) $fatal(1,"irq");
    end
  endtask
  task automatic inject(input [7:0] x);
    begin @(negedge clk); manual=1; valid=1; octet=x; end
  endtask
  task automatic finishPacket(input integer reason);
    begin
      @(negedge clk); manual=0; valid=0; bad=0;
      repeat(5) @(negedge clk); check(0,20,reason,'1); put(0,20,2047);
    end
  endtask
  integer i;
  initial begin
    repeat(4) @(negedge clk); resetn=1;
    put(0,0,7); put(1,0,5); put(0,24,40); put(1,24,40);
    put(0,8,8); put(0,64,32'h01000680); put(0,68,32'h00120000);
    runCmd(3,1025,1025);
    // SETUP, address zero EP0, token CRC5 0x02, DATA0.
    if(n!=14 || {stream[0],stream[1],stream[2],stream[3]}!==32'h2d0010c3) $fatal(1,"setup token");
    check(1,128,32'h01000680,'1); check(1,132,32'h00120000,'1);
    check(1,16,32'h30818,'1); check(0,28,3,'1);
    put(0,4,12'hb55); put(1,4,12'hb55);
    runCmd(2,2,2);
    if(n!=3 || {stream[0],stream[1],stream[2]}!==24'h69d555) $fatal(1,"nonzero token");
    put(1,0,13); runCmd(2,4,4); put(1,0,5);
    put(1,8,64);
    for(i=0;i<16;i=i+1) put(1,64+4*i,32'hfedc0010+i);
    put(1,12,2); runCmd(2,1,1);
    check(0,16,32'h24008,'1);
    for(i=0;i<16;i=i+1) check(0,128+4*i,32'hfedc0010+i,'1);
    put(0,8,9); put(0,64,32'h34333231); put(0,68,32'h38373635); put(0,72,57);
    runCmd(1,2,2); put(1,12,1); dropAck=1; runCmd(1,64,1); dropAck=0;
    // CRC-16/USB check value for ASCII 123456789 is B4C8.
    if(n!=15 || stream[3]!==8'h4b || {stream[14],stream[13]}!==16'hb4c8) $fatal(1,"data CRC");
    put(0,64,0); runCmd(1,1,256); check(1,128,32'h34333231,'1);
    put(0,8,0); put(1,12,1); runCmd(1,1,1); check(1,16,0,32'h7f00);
    put(1,4,1); runCmd(2,64,0);
    put(0,8,65); runCmd(1,512,0);
    put(0,64,0); lanes=5; put(0,64,'1); lanes=15; check(0,64,32'h00ff00ff,'1);
    // Replace peer with independent byte source. No reply to malformed data.
    link=0; clearEvents(); put(0,4,0); put(0,28,0);
    put(0,12,2); wait(!v[0]); inject(8'hc3); inject(0); inject(1); finishPacket(8);
    check(0,128,32'hfedc0010,'1);
    put(0,12,2); wait(!v[0]); inject(8'hd3); finishPacket(16);
    put(0,12,2); wait(!v[0]); inject(8'hc3); bad=1; finishPacket(32);
    put(0,12,2); wait(!v[0]); inject(8'hc3); inject(0); inject(0); finishPacket(1);
    put(0,12,2); wait(!v[0]); inject(8'h4b);
    for(i=0;i<67;i=i+1) inject(0);
    finishPacket(16); check(0,28,2,'1);
    put(0,0,5); inject(8'he1); inject(0); inject(0); finishPacket(8);
    inject(8'h69); inject(0); inject(8'h10); finishPacket(2);
    put(0,0,7); put(0,4,13); freeze=1; put(0,12,2);
    put(0,252,1,2);check(0,20,0,'1);
    repeat(3) @(negedge clk); rst=1; repeat(2) @(negedge clk); rst=0; freeze=0;
    check(0,20,128,'1); check(0,4,0,'1); check(0,16,0,'1);
    $display("PASS USB half=%0.3f ns",halfPeriod); $finish;
  end
endmodule
