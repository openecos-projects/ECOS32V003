`timescale 1ns/1ps
module tb;
  `include "axi.svh"
  bit [3:0] pins,itr;
  bit etr,pulsed;
  wire [3:0] dout,oe,cap,over;
  wire irq,update,trig,go,pulse;
  AxiLite4Gtim dut(`AXI,.dio_i(pins),.dio_o(dout),.dio_oen(oe),.etr(etr),.itr(itr),
    .dmaUpdate(update),.dmaCapture(cap),.dmaOver(over),.dmaTrigger(trig),.irq(irq),.trgo(go),
    .cascade_itr0IsPulse(pulsed),.cascade_itr1IsPulse(1'b1),.cascade_trgoIsPulse(pulse));
  localparam CR=0,CR2=4,SM=8,IE=12,SR=16,EG=20,CM=24,EN=32,CNT=36,PSC=40,ARR=44,RCR=48,CC=52,DCR=72,DMAR=76;
  // Cycle-accurate write, accounting for the factory's one-entry B half-pipe.
  task automatic wr1(input integer offset,data);
    br=1;if(bv) tick();wa=offset;wd=data;mask=15;aw=1;w=1;#1;eq({awr,wr},3,"ready");tick();aw=0;w=0;eq({bv,bresp},4,"commit");
  endtask
  task automatic drain;tick();br=0;endtask
  task automatic init;
    pins=0;itr=0;etr=0;pulsed=0;br=0;reset();
  endtask
  task automatic quadrature(input integer phase);
    pins=phase;repeat(4) tick();
  endtask
  integer i,j,k,expected,high,period,samples;
  // Table from the timer interface, independent of the DUT's filter state.
  task automatic filter_test(input integer code,ckd);
    init();put(CR,ckd<<8);put(CM,1|(code<<4));put(EN,1);put(IE,512);
    case(code)
      0:begin period=1<<ckd;samples=1;end
      1,2,3:begin period=1;samples=1<<code;end
      4,5,6,7,8,9:begin period=(2<<((code-4)/2))<<ckd;samples=code%2?8:6;end
      default:begin period=(code<13?16:32)<<ckd;samples=(code-10)%3==0?5:((code-10)%3==1?6:8);end
    endcase
    if(samples>1) begin
      pins=1;repeat((samples-1)*period) tick();pins=0;repeat(2*period+4) tick();get(SR,0);
    end
    pins=1;
    // The two synchronizer edges precede the first eligible sample.
    for(integer t=1;t<=2+(samples-1)*period;t++) begin tick();eq(cap,0,"filter early");end
    repeat(period+2) tick();get(SR,2);get(CC,0);get(SR,0);
  endtask
  initial begin
    init();get(ARR,-1);get(CNT,0);get(SR,0);eq(oe,0,"reset");
    put(CNT,'h12345678);put(CNT,'hffffffff,5);get(CNT,'h12ff56ff);
    put(IE,'h5f5f);wr1(EG,'h5f);eq({trig,cap,update},63,"DMA events");drain();eq({trig,cap,update},0,"one cycle");
    eq(irq,1,"IRQ");get(SR,'h5f);put(SR,0,2);get(SR,'h5f);put(SR,0);eq(irq,0,"W0C");
    put(DCR,'h30d);for(i=0;i<4;i++) put(DMAR,100+i);for(i=0;i<4;i++) get(DMAR,100+i);
    put(DCR,'h110);put(DMAR,9);get(CC+12,103);get(DMAR,0);
    put(DCR,'h10c);put(DMAR,255,2);put(DMAR,4);get(RCR,4);get(CC,100);
    // Shared DMAR index, concurrent read/write. First transfer must snapshot
    // CCR1 and the deferred write must land on CCR2, advancing exactly twice.
    put(DCR,'h10d);ra=DMAR;wa=DMAR;wd=234;mask=15;ar=1;aw=1;w=1;#1;
    eq({arr,awr,wr},4,"DMAR read wins");tick();ar=0;eq({rv,rd[15:0]},65536+100,"DMAR snapshot");
    eq({awr,wr},3,"DMAR retry");tick();aw=0;w=0;eq({bv,bresp},4,"DMAR B");
    repeat(4) begin tick();eq(rd,100,"DMAR held");end
    br=1;rr=1;tick();br=0;rr=0;get(DMAR,100);get(DMAR,234);
    // Update and W0C collide on the overflow edge, with URS masking UG.
    init();put(ARR,1);put(IE,257);wr1(CR,5);wr1(SR,0);eq({irq,update},3,"new event wins");
    init();wr1(CNT,-2);wr1(CR,1);wr1(CNT,5);wr1(CR,0);drain();get(CNT,7);get(SR,0);
    put(ARR,9);put(CR,16);put(EG,1);get(CNT,9);
    wr1(CR,17);repeat(9) tick();wr1(CR,16);drain();get(CNT,9);
    init();put(IE,256);put(PSC,2);put(ARR,3);put(RCR,1);put(EG,1);wr1(CR,1);
    for(i=1;i<=72;i++) begin tick();eq(update,i%24==0,"PSC RCR period");end
    init();put(ARR,1);put(IE,256);put(RCR,7);put(EG,1);wr1(CR,1);
    for(i=1;i<=40;i++) begin if(i==16) wr1(RCR,3);else tick();eq(update,i==16||i==32||i==40,"RCR reload boundary");end
    init();put(ARR,1);put(IE,256);put(RCR,255);put(EG,1);wr1(CR,1);
    repeat(511) begin tick();eq(update,0,"max repeat");end tick();eq(update,1,"max reload");
    init();put(CR,128);put(ARR,7);put(CM,'h68);put(CC,3);put(EN,1);put(EG,1);
    put(ARR,15);put(CC,5);wr1(CR,129);
    for(i=0;i<24;i++) begin eq(dout,i<3||(i>=8&&i<13),"ARR CCR shadow");tick();end
    for(j=0;j<2;j++) for(k=0;k<=9;k++) begin
      init();put(ARR,8);put(CC,k);put(CM,(6+j)<<4);put(EN,1);wr1(CR,'h61);high=0;
      for(i=0;i<16;i++) begin high+=dout[0];eq(dout,((i<k || i>=16-k)^j) && (k<=8) || (k>8&&!j),"center PWM");tick();end
      expected=k>=8?16:2*k;eq(high,j?16-expected:expected,"center duty");
    end
    // CMS1 down-only, CMS2 up-only and CMS3 both directions.
    for(j=1;j<=3;j++) begin
      init();put(ARR,4);put(CC,2);put(IE,512);wr1(CR,1|(j<<5));
      for(i=1;i<=16;i++) begin
        tick();eq(cap,(i%8==2 && j!=1)||(i%8==6 && j!=2),"CMS compare direction");
      end
    end
    init();put(ARR,4);wr1(CR,'h61);repeat(4) tick();wr1(EG,1);wr1(CR,'h60);drain();get(CNT,2);get(CR,'h60);
    init();put(ARR,1);wr1(CR,9);tick();wr1(CR,9);drain();get(CR,8);get(CNT,0);
    init();put(CM,'h3020);put(CM+4,'h5040);put(EN,'h1111);eq(dout,8,"forced");
    put(EG,4);eq(dout,10,"software toggle");put(EG,4);eq(dout,8,"software toggle back");
    put(CM,16);put(EG,2);eq(dout,9,"software set");put(CM,32);put(EG,2);eq(dout,8,"software clear");
    for(j=1;j<=3;j++) begin
      init();put(CM,'h101);put(SM,j);put(CNT,100);put(CR,1);
      repeat(8) begin quadrature(1);quadrature(3);quadrature(2);quadrature(0);end
      get(CNT,j==3?132:116);get(CR,1);
      repeat(8) begin quadrature(2);quadrature(3);quadrature(1);quadrature(0);end
      get(CNT,100);get(CR,17);quadrature(3);get(CNT,100);
    end
    for(j=0;j<4;j++) begin
      init();put(CM,1|(j<<2));put(EN,1);put(IE,514);put(CNT,42);
      for(i=1;i<=(1<<j);i++) begin pins=1;repeat(3) tick();eq(cap,i==(1<<j),"IC prescaler");pins=0;repeat(3) tick();end
      eq(irq,1,"capture IRQ");wr1(EG,2);eq(over,1,"capture overrun");drain();get(CC,42);get(SR,512);put(SR,0);get(SR,0);
      put(SM,'h4000|(j<<12));put(CR,1);repeat(16) begin etr=1;repeat(5) tick();etr=0;repeat(5) tick();end get(CNT,42+(16>>j));
    end
    init();put(CM,'h1111);put(CM+4,'h1111);put(EN,'h9999);put(CNT,'h80000001);
    pins=15;tick();pins=0;repeat(9) tick();get(SR,0);pins=15;repeat(8) tick();get(SR,30);
    for(i=0;i<4;i++) get(CC+4*i,'h80000001);get(SR,0);pins=0;repeat(8) tick();get(SR,30);
    init();put(CM,2);put(EN,3);pins=2;repeat(5) tick();get(SR,0);pins=0;repeat(5) tick();get(SR,2);
    init();put(SM,7);put(CR,1);itr=1;repeat(9) tick();itr=0;tick();get(CNT,1);
    pulsed=1;itr=1;repeat(7) tick();itr=0;tick();get(CNT,8);
    put(SM,5);itr=1;repeat(10) tick();itr=0;get(CNT,18);
    put(CR,0);put(SM,4);itr=1;tick();itr=0;get(CNT,0);
    put(SM,6);put(ARR,5);put(CR,8);put(CR2,32);put(IE,256);itr=1;tick();itr=0;
    repeat(5) tick();eq({pulse,go},3,"TRGO before terminal");tick();eq(update,1,"one shot update");get(CR,8);get(CNT,0);
    for(j=0;j<2;j++) begin
      init();put(CM,'h64+(j<<4));put(EN,1);put(SM,6);put(ARR,7);put(CR,8);
      itr=1;tick();eq(dout,!j,"fast accepted");itr=0;tick();eq(dout,j,"fast single sample");
      itr=1;tick();eq(dout,j,"ignore running retrigger");itr=0;repeat(7) tick();get(CR,8);
    end
    for(j=0;j<3;j++) for(k=0;k<16;k++) filter_test(k,j);
    // TI1 XOR combines all three Hall inputs and accepts either edge.
    init();put(CR2,128);put(CM,1);put(EN,11);put(IE,512);
    for(j=0;j<6;j++) begin
      pins=pins^(1<<(j%3));repeat(3) tick();eq(cap,1,"Hall XOR");get(CC,0);
    end
    // External clock via TI1 edge detector, including both polarities.
    init();put(SM,'h47);put(CR,1);repeat(9) begin pins=1;repeat(4) tick();pins=0;repeat(4) tick();end get(CNT,18);
    // A stalled capture snapshot must not consume a later capture.
    init();put(CM,1);put(CNT,55);put(EG,2);ra=CC;ar=1;tick();ar=0;
    put(CNT,77);put(EG,2);eq({rv,rresp},4,"held R");eq(rd,55,"held old CCR");
    rr=1;tick();rr=0;get(SR,2);get(CC,77);get(SR,0);
    // Disable updates and suppress software requests independently.
    init();put(IE,256);put(CR,2);put(EG,1);get(SR,0);put(CR,4);put(EG,1);get(SR,0);
    put(CR2,8);put(IE,'h1e00);wr1(EG,1);eq(cap,15,"CCDS");drain();
    $display("PASS GTIM %0d MHz checks=%0d",`MHZ,checks);$finish;
  end
endmodule
