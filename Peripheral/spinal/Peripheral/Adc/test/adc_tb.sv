`timescale 1ns/1ps
module adc_tb;
  localparam [31:0] BASE=32'h40030000;
  reg clk=0, resetn=0, trigger=0, valid=0;
  reg [11:0] sample=0;
  wire irq,dma,busy,start;
  wire [3:0] channel;
  wire [7:0] tag;
  reg [7:0] responseTag=0;
  reg axi_aw_valid=0, axi_w_valid=0, axi_b_ready=0, axi_ar_valid=0, axi_r_ready=0;
  reg [31:0] axi_aw_payload_addr=0, axi_ar_payload_addr=0, axi_w_payload_data=0;
  reg [3:0] axi_w_payload_strb=0;
  wire [2:0] axi_aw_payload_prot=0, axi_ar_payload_prot=0;
  wire axi_aw_ready, axi_w_ready, axi_b_valid, axi_ar_ready, axi_r_valid;
  wire [1:0] axi_b_payload_resp, axi_r_payload_resp;
  wire [31:0] axi_r_payload_data;
  AxiLite4Adc dut(.*);
  always #(500.0/`MHZ) clk=~clk;
  integer cycles=0, requests=0, consumed=0, checks=0, last_cycle=0, last_channel=0;
  always @(posedge clk) begin
    cycles=cycles+1;
    if(cycles>5000) $fatal(1,"timeout at request %d",requests);
    if(start) begin
      if(!busy || channel>9 || requests!=consumed || cycles==last_cycle+1) $fatal(1,"unexpected start");
      requests=requests+1; last_cycle=cycles; last_channel=channel;
    end
  end
  task automatic tick; @(negedge clk); endtask
  task automatic check(input logic ok);
    begin checks=checks+1; if(ok!==1) $fatal(1,"check %0d cycle %0d request %0d",checks,cycles,requests); end
  endtask
  task automatic wr(input integer off,input [31:0] value,input [3:0] st=15,input [1:0] resp=0);
    begin
      axi_aw_payload_addr=BASE+off; axi_w_payload_data=value; axi_w_payload_strb=st;
      fork
        begin if(cycles%2) tick(); axi_aw_valid=1; do tick(); while(axi_aw_ready); axi_aw_valid=0; end
        begin if(!(cycles%2)) tick(); axi_w_valid=1; do tick(); while(axi_w_ready); axi_w_valid=0; end
      join
      while(!axi_b_valid) tick();
      repeat(2) begin check(axi_b_valid && axi_b_payload_resp===resp && !axi_aw_ready && !axi_w_ready); tick(); end
      axi_b_ready=1; tick(); axi_b_ready=0;
    end
  endtask
  task automatic ar(input integer off);
    begin
      check(axi_ar_ready); axi_ar_payload_addr=BASE+off; axi_ar_valid=1; tick(); axi_ar_valid=0;
      check(axi_r_valid && !axi_ar_ready);
    end
  endtask
  task automatic finish_read(input [31:0] value,input [1:0] resp=0);
    begin
      repeat(3) begin
        if(axi_r_payload_data!==value) $fatal(1,"addr %h expected %h got %h cycle %d",axi_ar_payload_addr,value,axi_r_payload_data,cycles);
        check(axi_r_valid && axi_r_payload_resp===resp); tick();
      end
      axi_r_ready=1; tick(); axi_r_ready=0;
    end
  endtask
  task automatic rd(input integer off,input [31:0] value,input [1:0] resp=0);
    begin ar(off); finish_read(value,resp); end
  endtask
  task automatic pulse; begin trigger=1; tick(); trigger=0; end endtask
  task automatic request(input integer ch);
    begin while(requests==consumed) tick(); check(last_channel==ch); consumed=consumed+1; end
  endtask
  // Synchronous analog adapter. The caller controls delay and conversion code.
  task automatic reply(input [11:0] code);
    begin responseTag=tag;sample=code; valid=1; tick(); valid=0; sample=0; end
  endtask
  integer i,t;
  initial begin
    repeat(4) tick(); resetn=1; tick();
    check(!busy && !dma && !irq && !start);
    rd(8,0); rd(24,'h01000000); rd(44,'h0fff0000);
    rd(17,0,2); rd('h1000,0,2); wr(16,1,15,2); wr(5,1,15,2);
    wr(32,'h76543210); wr(36,'h98); wr(28,9); wr(24,3,1); rd(24,'h01000003);
    wr(12,1); wr(0,'h15); wr(4,1,2); reply(123); check(!busy);
    pulse(); t=cycles; request(0); check(last_cycle-t==5);
    // Empty read held across completion must leave the new result pending.
    ar(16); reply('habc); check(dma && irq); finish_read(0); check(dma && irq);
    ar(16); repeat(12) begin tick(); check(dma && irq && requests==1); end
    finish_read('habc); check(!dma && !irq);
    for(i=1;i<10;i=i+1) begin
      request(i); reply(i*101); check(dma && irq); rd(16,i*101); check(!dma && !irq);
    end
    check(!busy); rd(8,4); wr(8,4); rd(8,0);
    // Inject a two-entry sequence into a running continuous scan.
    wr(0,0); wr(28,'h11); wr(40,'h89); wr(44,'h00200010); wr(12,'h10);
    wr(0,'h2f); wr(4,1); request(0); pulse(); pulse(); reply(16);
    request(9); reply(32); check(!irq); rd(8,'h123);
    rd(20,32); request(8); reply(33); check(irq); rd(20,33);
    rd(8,'h139); wr(8,'h38); check(!irq); rd(16,16);
    request(1); reply(15); check(irq); rd(16,15); request(0); reply(20);
    rd(8,'h115); wr(0,0); check(!busy); rd(16,20); wr(8,'hfc);
    // Bad lengths, bad channels and protected configuration writes.
    wr(28,10); wr(0,1); wr(4,1); rd(8,128); wr(8,128);
    wr(28,0); rd(28,10); rd(8,128); wr(0,0); wr(28,0); wr(32,10);
    wr(8,128); wr(0,1); wr(4,1); rd(8,128); wr(0,0); wr(8,128);
    // Disable with a request in flight and ignore the cancelled response.
    wr(32,7); wr(0,1); wr(4,1); request(7); wr(0,0); check(busy); reply(123); rd(8,0);
    // Last allowed response wins. Missing the same deadline disables EN.
    wr(24,'h00030000); wr(12,64); wr(0,5); pulse(); request(7);
    repeat(2) tick(); reply('hfff); rd(16,'hfff); rd(8,4); wr(8,4);
    pulse(); request(7); repeat(2) tick(); check(busy); tick(); check(!busy && irq);
    reply(999); rd(8,64); rd(0,4); wr(8,64); check(!irq);
    wr(24,'h00030000);wr(0,'h15);pulse();request(7);
    responseTag=tag-1;sample='hbad;valid=1;tick();valid=0;check(!dma && busy);
    reply('h012);check(dma);rd(16,'h012);wr(0,0);wr(8,4);
    wr(24,0); wr(0,5); pulse(); request(7); reply(0); rd(8,5); rd(16,0);
    // Both software commands on one edge. Hold JDR while regular proceeds.
    wr(0,0); wr(8,'hfc); wr(24,'h00400000); wr(0,1); wr(4,3);
    request(9); reply(123); ar(20); request(7); reply(456);
    finish_read(123); rd(8,13); rd(16,456);
    // An invalid window cannot issue a conversion.
    wr(0,0); wr(8,'hfc); wr(44,'h00100011); wr(0,33); wr(4,1); rd(8,128);
    check(requests==consumed);
    $display("PASS ADC %0d MHz %0d checks %0d requests",`MHZ,checks,requests);
    $finish;
  end
endmodule
