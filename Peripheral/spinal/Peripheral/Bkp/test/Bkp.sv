`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  bit coldResetn,dbp,backupReset,tamper,second,alarm,calClock;
  wire irq,tamperFlag,rtcOut,rtcOe;
  AxiLite4Bkp dut(`AXI,.coldResetn(coldResetn),.dbp(dbp),.backupReset(backupReset),
    .tamper(tamper),.second(second),.alarm(alarm),.calClock(calClock),
    .irq(irq),.tamperFlag(tamperFlag),.rtcOut(rtcOut),.rtcOe(rtcOe));
  localparam B=32'h40015000, DR=B+4, RTC=B+'h2c, CR=B+'h30, CSR=B+'h34;
  task automatic flags(input bit eventFlag,pending);
    eq({tamperFlag,irq},{eventFlag,pending},"TEF/IRQ");
  endtask
  task automatic clearCheck;
    integer j;
    for(j=1;j<=13;j++) get(B+j*4,0);
    flags(0,0); eq({rtcOe,rtcOut},0,"outputs off");
  endtask
  task automatic issue(input integer address,d);
    wa=address; wd=d; mask=15; aw=1; w=1; #1; eq({awr,wr},3,"accept");
    tick(); aw=0; w=0;
  endtask
  task automatic drain(input [1:0] resp);
    eq({bv,bresp},{1'b1,resp},"commit"); br=1; tick(); br=0;
  endtask
  task automatic invalid(input integer address);
    issue(address,1); tick(); drain(2);
    ra=address; ar=1; tick(); ar=0; eq({rv,rresp},6,"read SLVERR"); eq(rd,0,"invalid data");
    rr=1; tick(); rr=0;
  endtask
  integer i,j;
  initial begin
    coldResetn=1; #1; coldResetn=0; reset(); coldResetn=1; repeat(4) tick();
    clearCheck();
    for(i=1;i<=13;i++) put(B+i*4,-1);
    clearCheck(); dbp=1;
    invalid(B); invalid(B-4); invalid(DR+1); invalid(CSR+4); invalid(DR+4096);
    for(i=1;i<=10;i++) put(B+i*4,'hffffa500+i);
    tamper=1; reset(); flags(0,0);
    for(i=1;i<=10;i++) get(B+i*4,'ha500+i);
    put(DR,'h3210,1); get(DR,'ha510); put(DR,'h8765,2); get(DR,'h8710);
    put(DR,-1,12); put(DR,0,0); get(DR,'h8710);
    issue(DR,0); dbp=0; tick(); drain(0); get(DR,'h8710); dbp=1;
    for(i=0;i<8;i++) begin
      put(RTC,(i<<7)|'h55); get(RTC,(i<<7)|'h55);
      for(j=0;j<8;j++) begin
        {second,alarm,calClock}=j[2:0]; #1;
        eq(rtcOe,|i[1:0],"RTC OE");
        eq(rtcOut,i[0]?calClock:(i[1]&&(i[2]?second:alarm)),"RTC mux");
      end
    end
    // High is inactive with TPAL set. A low level must traverse both stages.
    put(CSR,4); put(CR,3); reset(); get(CR,3); get(RTC,'h3d5); get(CSR,4);
    eq({rtcOe,rtcOut},0,"TPE owns pad"); flags(0,0); get(DR,'h8710);
    tamper=0; tick(); flags(0,0); issue(DR,'hbeef); flags(0,0);
    tick(); flags(1,1); drain(0); get(CSR,'h304);
    for(i=1;i<=10;i++) begin put(B+i*4,i); get(B+i*4,0); end
    dbp=0; put(CSR,7); reset(); flags(1,1); get(CSR,'h304);
    dbp=1; put(CSR,7); flags(1,0); get(CSR,'h104);
    tamper=1; repeat(3) tick(); put(DR,123); get(DR,0); flags(1,0);
    put(CSR,1); flags(0,0); put(DR,123); get(DR,123);
    // Reversing polarity activates the already high input, with IRQ masked.
    put(CR,1); flags(1,0); get(CSR,'h100); get(DR,0);
    tamper=0; repeat(3) tick(); put(CSR,5); flags(0,0);
    // Detection remains live during ordinary bus reset.
    put(DR,456); resetn=0; tamper=1; repeat(5) tick(); flags(1,1);
    resetn=1; tick(); get(DR,0); get(CSR,'h304);
    put(CSR,0); flags(1,0); get(CSR,'h300);
    put(CR,0); put(CSR,5); flags(0,1); get(CSR,'h204);
    put(DR,789); issue(DR,999); backupReset=1; tick(); backupReset=0; drain(0);
    clearCheck(); put(DR,123); put(RTC,128); dbp=0;
    coldResetn=0; repeat(3) tick(); coldResetn=1; repeat(4) tick(); clearCheck();
    $display("PASS BKP %0d MHz %0d checks",`MHZ,checks); $finish;
  end
endmodule
