`timescale 1ns/1ps
module tb;
  localparam BASE=32'h40014000, CR=0, SR=4, PRL=8, DIV=12, CNT=16, ALR=20, CAL=24, STAT=28;
`ifdef EXTERNAL
  localparam EXT=4, LOAD=39999;
`else
  localparam EXT=0, LOAD=32767;
`endif
  bit clk, lsi, halt, freeze, dbp, backupReset;
  logic resetn, coldResetn;
  bit aw,w,br,ar,rr;
  bit [31:0] wa,ra,wd;
  bit [3:0] mask;
  wire awr,wr,bv,arr,rv,irq,alarm,second,calClock;
  wire [31:0] rd;
  wire [1:0] bresp,rresp;
  integer checks=0,order=0,cycles=0;
  always #(500.0/`MHZ) if(!halt) clk=!clk;
  always #12500 if(!freeze) lsi=!lsi;
  always @(posedge clk) cycles++;
  AxiLite4Rtc dut(.clk(clk),.resetn(resetn),.coldResetn(coldResetn),.dbp(dbp),.backupReset(backupReset),
`ifdef EXTERNAL
    .lsi(lsi),
`endif
    .irq(irq),.alarm(alarm),.second(second),.calClock(calClock),
    .axi_aw_valid(aw),.axi_aw_ready(awr),.axi_aw_payload_addr(wa),.axi_aw_payload_prot(3'b0),
    .axi_w_valid(w),.axi_w_ready(wr),.axi_w_payload_data(wd),.axi_w_payload_strb(mask),
    .axi_b_valid(bv),.axi_b_ready(br),.axi_b_payload_resp(bresp),.axi_ar_valid(ar),.axi_ar_ready(arr),
    .axi_ar_payload_addr(ra),.axi_ar_payload_prot(3'b0),.axi_r_valid(rv),.axi_r_ready(rr),
    .axi_r_payload_data(rd),.axi_r_payload_resp(rresp));
  task automatic tick; @(posedge clk); #1; endtask
  task automatic eq(input [31:0] actual,expected,input string msg);
    if(actual!==expected || ^actual===1'bx) $fatal(1,"%s at %t got %h want %h AR=%h AW=%h",msg,$time,actual,expected,ra,wa);
    checks++;
  endtask
  task automatic put(input integer offset,data,input [3:0] lanes=15,input bit err=0);
    wa=BASE+offset;wd=data;mask=lanes;
    fork
      begin if(order%3==0) repeat(2) tick(); aw=1; do @(posedge clk); while(!awr); #1; aw=0; end
      begin if(order%3==1) repeat(2) tick(); w=1; do @(posedge clk); while(!wr); #1; w=0; end
    join
    order++; tick();
    repeat(2) begin eq({bv,bresp},err?6:4,"B response"); tick(); end
    br=1;tick();br=0;
  endtask
  task automatic read(input integer offset,output reg [31:0] data,input bit err=0);
    ra=BASE+offset;ar=1;do @(posedge clk);while(!arr);#1;ar=0;data=rd;
    repeat(2) begin eq({rv,rresp},err?6:4,"R response");eq(rd,data,"R stable");tick();end
    rr=1;tick();rr=0;
  endtask
  task automatic get(input integer offset,expected);
    reg [31:0] v;read(offset,v);eq(v,expected,"readback");
  endtask
  task automatic idle;
    reg [31:0] v;
    repeat(12) begin
      if(EXT) begin @(posedge lsi); repeat(6) tick(); end
      read(STAT,v);
      if(v==(EXT|2)) disable idle;
    end
    $fatal(1,"RTC command timeout");
  endtask
  task automatic send(input integer offset,data); put(offset,data); idle(); endtask
  task automatic clearBackup;
    backupReset=1;tick();backupReset=0;repeat(5) tick();
    eq({irq,alarm,second,calClock},0,"backup clear");
  endtask
  task automatic defaults;
    get(CR,0);get(SR,0);get(PRL,LOAD);get(DIV,LOAD);get(CNT,0);get(ALR,-1);get(CAL,0);
  endtask
  initial #150000000 $fatal(1,"watchdog");
  integer startCycle, num;
  reg [31:0] value;
  initial begin
    resetn=1;coldResetn=1;#1;resetn=0;coldResetn=0;
    repeat(5) tick(); coldResetn=1;resetn=1;repeat(8) tick();
    idle();defaults();put(CR,1,15,1);dbp=1;
    put(CR,1,1,1);put(CR,1,0);put(CR,16,15,1);put(PRL,1<<20,15,1);
    put(SR,8,15,1);put(CAL,256,15,1);put(DIV,0,15,1);put(STAT,0,15,1);
    put(32,1,15,1);put(2,1,15,1);read(1,value,1);read(32,value,1);get(CR,0);
    send(PRL,31);send(CNT,-1);send(ALR,0);send(CAL,17);
    get(CNT,-1);get(DIV,31);get(CAL,17);get(ALR,0);
    send(CR,15);
`ifdef EXTERNAL
    halt=1; @(posedge second); #1;eq({irq,alarm},0,"interrupts wait for sys");
    @(posedge lsi); #1;eq(second,0,"one LSI pulse");halt=0;
    repeat(4) @(posedge lsi); // drain the image frozen while sys was halted
`else
    @(posedge second); #1;startCycle=cycles;
    @(negedge second); #1;
    num=(`MHZ*1000000)/32768;
    if(cycles-startCycle!=num && cycles-startCycle!=num+1) $fatal(1,"pulse width");
`endif
    repeat(12) tick();idle();get(CNT,0);get(SR,7);eq({irq,alarm},3,"alarm wrap");
    send(CR,8);eq({irq,alarm},2,"overflow only");
    send(SR,4);get(SR,3);eq(irq,0,"overflow cleared");
    send(CR,4);eq({irq,alarm},3,"alarm only");send(SR,2);get(SR,1);eq({irq,alarm},0,"alarm cleared");
    send(CR,2);eq(irq,1,"seconds only");
    resetn=0;repeat(5) tick();resetn=1;repeat(6) tick();
    get(SR,1);get(CR,2);get(PRL,31);get(ALR,0);get(CAL,17);eq(irq,1,"warm reset retention");
    send(SR,1);get(SR,0);eq(irq,0,"all clear");
`ifdef EXTERNAL
    // A posted command survives a warm reset even when the LSI cannot acknowledge.
    freeze=1;put(PRL,20'hfffff);resetn=0;repeat(5) tick();resetn=1;repeat(5) tick();
    get(STAT,7);get(PRL,31);freeze=0;idle();get(PRL,20'hfffff);get(DIV,20'hfffff);
    send(CAL,0);
    freeze=1;put(CNT,32'habcdef12);get(STAT,7);put(ALR,99,15,1);get(CNT,0);
    clearBackup();get(STAT,4);defaults();freeze=0;idle();defaults();
    // The reset must cancel a token of either polarity, even before VALID.
    freeze=1;clearBackup();put(ALR,123);get(STAT,5);clearBackup();get(STAT,4);
    freeze=0;idle();defaults();
    send(PRL,0);send(CAL,255);put(CR,1);
    halt=1;@(posedge second);#1;
    repeat(4111) begin @(posedge lsi);#1;eq(second,1,"cal normal tick");end
    @(posedge lsi);#1;eq(second,0,"cal dropped tick");
    @(posedge lsi);#1;eq(second,1,"cal resume");
    freeze=1;halt=0;repeat(10) tick();freeze=0;idle();read(CNT,value);
    if(value<4113 || value>4116) $fatal(1,"stopped system count %d",value);
    send(CR,3);send(SR,1);get(SR,1);eq(irq,1,"hardware set wins over W1C");
    freeze=1;clearBackup();defaults();freeze=0;idle();defaults();
    @(posedge calClock);repeat(32) @(posedge lsi);#1;eq(calClock,0,"LSI /64 low");
    repeat(32) @(posedge lsi);#1;eq(calClock,1,"LSI /64 high");
`else
    clearBackup();startCycle=cycles-3;defaults();
    // With two release flops the first active cycle is the third edge after reset.
    @(posedge calClock);#1;eq(cycles-startCycle,(`MHZ*1000000+1023)/1024,"MPC first /64 rising");
    @(negedge calClock);#1;eq(cycles-startCycle,(`MHZ*1000000+511)/512,"MPC /64 falling");
    @(posedge calClock);#1;eq(cycles-startCycle,(3*`MHZ*1000000+1023)/1024,"MPC /64 rising");
`endif
    send(CNT,123);coldResetn=0;repeat(3) tick();coldResetn=1;repeat(6) tick();defaults();
    $display("PASS RTC %0d MHz ext=%0d checks=%0d",`MHZ,EXT!=0,checks);$finish;
  end
endmodule
