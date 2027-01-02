  // T06.6: an ignored trigger still reports the event, but cannot inject an OCxFE pulse.
  task automatic opm_fast_tests;
    integer dt,pwm2,collision,i;
    reg [2:0] idle;
    begin
      for(dt=0;dt<=2;dt+=2) for(pwm2=0;pwm2<=1;pwm2++) for(collision=0;collision<=1;collision++) begin
        rst; put(ARR,7); put(CCR1,3); put(CCR4,3);
        put(CCM1,pwm2 ? 'h74 : 'h64); put(CCM2,pwm2 ? 'h7400 : 'h6400);
        put(CCER,'h1005); put(DT,dt); put(SMCR,6); put(DIER,'h4040);
        put(CR1,'h68); put(BDTR,'h8000); repeat(3) tick;
        itr=1; tick; itr=0; eq(dut.core_r1_value[0],1,"OPM trigger starts");
        put(SR,0); repeat(5) tick;
        idle=pwm2 ? 3'b101 : 3'b010;
        eq(dut.core_cnt,6,"before top"); eq({outp[0],negp[0],outp[3]},idle,"before OPM stop");
        itr=collision;
        for(i=0;i<4;i++) begin
          tick; itr=0;
          eq(dut.core_cnt,7,"OPM stays at top"); eq(dut.core_r1_value[0],0,"OPM stop wins");
          eq(dut.core_sr[6],collision,"TIF"); eq(irq[2],collision,"trigger IRQ");
          eq(dma[6],collision && i==0,"trigger DMA"); eq({oe,noe},{4'h9,3'h1},"OPM enables");
          eq({outp[0],negp[0],outp[3]},idle,"no OCFE pulse at stop");
        end
      end
      rst; put(ARR,15); put(CCR1,3); put(CCM1,'h64); put(CCER,1); put(BDTR,'h8000);
      put(SMCR,6); put(CR1,9); repeat(7) tick; eq(outp,0,"pulse ended");
      itr=1; tick; itr=0; eq(outp,0,"no OCFE retrigger while running");
      eq(dut.core_r1_value[0],1,"still running"); eq(dut.core_sr[6],1,"running TIF");
    end
  endtask

  task automatic output_tests;
    integer i,j,k,pol,en,p,idle,run,oss,expectOE,expectO,expected,side,chosen,active;
    begin
      rst; put(CCM1,'h5050); put(CCM2,'h5050); put(DT,4); put(BDTR,'h8000);
      put(CCER,5); put(CCER,'h55); put(CCER,'h1555); tick;
      eq(outp,8,"CH4 bypass"); tick; eq(outp,9,"DT pair1"); tick; eq(outp,11,"DT pair2"); tick; eq(outp,15,"DT pair3");
      put(CCM1,'h4040); put(CCM2,'h4040); put(CCM1,'h5040); repeat(2) tick;
      eq(negp,1,"DT stagger"); tick; eq(negp,5,"DT canceled pair2"); tick; eq(outp,2,"DT new target");
      for(pol=0;pol<=1;pol++) begin
        rst; bkin=!pol; put(CCM1,'h5050); put(CCM2,'h5050); put(CCER,'h1555); put(DT,2);
        put(BDTR,'h9000+(pol<<13)); repeat(2) tick;
        eq({oe,noe},127,"all seven OE"); eq({outp,negp},120,"main active");
        // clk is stopped throughout this pulse. Check both assertion and retained shutdown.
        #1 bkin=pol; #2; eq({oe,noe,outp,negp},0,"async break"); bkin=!pol; #1; eq({oe,noe},0,"latched");
        put(BDTR,'h9000+(pol<<13)); eq(dut.core_bdtr[15],0,"early MOE ignored"); eq(dut.core_sr[7],1,"BIF");
        bkin=pol; #1; bkin=!pol; tick; tick; eq({oe,noe},0,"synchronous release");
        put(SR,0); eq(dut.core_sr[7],0,"clear BIF"); eq(oe,0,"BIF cannot rearm");
        put(BDTR,'h9000+(pol<<13)); eq(outp,8,"CH4 restarts directly"); tick; eq(outp,8,"wait N-1"); tick; eq(outp,15,"restart N");
        put(EGR,128); eq({oe,noe},0,"BG"); put(BDTR,'h5000+(pol<<13)); put(EGR,1); eq(dut.core_bdtr[15],1,"AOE");
        tick; tick; eq(outp,15,"AOE full delay");
      end
      rst; put(CCM1,'h50); put(CCER,5); put(BDTR,'h8000);
      // Truth table for both halves, including high-Z, idle levels, polarity and single-sided enable.
      for(i=0;i<512;i++) begin
        en=i&3; p=(i>>2)&3; idle=(i>>4)&3; run=(i>>6)&1; oss=(i>>7)&3;
        put(CR2,idle<<8); put(CCER,(en&1)+((en&2)<<1)+((p&1)<<1)+((p&2)<<2)); put(BDTR,(run<<15)+(oss<<10));
        for(side=0;side<2;side++) begin
          chosen=(en>>side)&1; active=(side==0 && chosen);
          expectOE=en!=0 && (run ? (chosen || (oss&2)) : (oss&1));
          expectO=expectOE && (run ? (active ^ ((p>>side)&1)) : ((idle>>side)&1));
          eq(side ? noe[0] : oe[0],expectOE,"OUT OE"); eq(side ? negp[0] : outp[0],expectO,"OUT level");
        end
      end
      for(i=0;i<4;i++) begin
        rst; put(DT,40); put(BDTR,i<<8); put(DT,80); get(DT,i==0 ? 80 : 40);
        put(BDTR,'h7f00); get(BDTR,(i<<8)|(i==0 ? 'h7c00 : i==1 ? 'hc00 : 0));
        put(CR2,'h7f00); get(CR2,i==0 ? 'h7f00 : 0);
        put(CCER,'haaaa); get(CCER,i<2 ? 'haaaa : 0); put(CCM1,'h7878); get(CCM1,i<3 ? 'h7878 : 0);
        put(DCR,17); put(DMAR,0); get(BDTR,(i<<8));
      end
      rst; put(CR2,1); put(CCER,'h555); put(CCM1,'h5050); put(CCM2,'h50); put(BDTR,'h8000); eq(oe,0,"COM buffered");
      put(EGR,'h21); eq(outp,7,"COM all three"); put(CCM1,'h4040); put(CCM2,'h40); put(EGR,'ha1);
      eq(oe,0,"T06.7 break wins"); put(BDTR,'h8000); eq(negp,7,"COM committed under break");
      rst; put(ARR,7); put(CCR1,3); put(CCR2,3); put(CCM1,'h7060); put(CCER,'h55); put(BDTR,'h8000); put(CR1,1);
      for(i=0;i<32;i++) begin
        eq(outp,i%8<3 ? 1:2,"PWM1/2"); eq(negp,i%8<3 ? 2:1,"complement"); tick;
      end
      rst; put(CCER,1); put(BDTR,'h8000); put(CCM1,'h10); put(EGR,2); eq(outp,1,"set on CC1G");
      put(CCM1,0); put(EGR,2); eq(outp,1,"freeze"); put(CCM1,'h20); put(EGR,2); eq(outp,0,"clear on CC1G");
      put(CCM1,'h30); put(EGR,2); eq(outp,1,"toggle"); put(EGR,2); eq(outp,0,"toggle back");
      put(CCM1,'hd0); etr=1; repeat(3) tick; eq(outp,0,"ETRF clear"); etr=0; repeat(3) tick; eq(outp,0,"clear held"); put(EGR,1); eq(outp,1,"clear released");
      rst; put(CCER,1); put(BDTR,'h8000); put(CCM1,'h64); put(SMCR,6); itr=1; tick; eq(outp,1,"OCFE");
      opm_fast_tests;
      // Six-step bridge: one sourcing phase, one sinking phase, one floating.
      // CCPC buffers all three enables and modes until the same COM edge.
      rst;put(CR2,1);put(DT,2);put(BDTR,'hb000);put(DIER,'h2000);
      for(i=0;i<12;i++) begin
        j=(i/2)%3; k=(j+1+(i%2))%3;
        put(CCM1,'h4040|((j==0)?'h10:(j==1)?'h1000:0));
        put(CCM2,j==2?'h50:'h40);
        put(CCER,(1<<(4*j))|(4<<(4*k)));
        if(i>0) eq({outp,negp},expected,"COM preload isolation");
        put(EGR,32);eq(dma[5],1,"COM DMA");
        expected=(8<<j)|(1<<k);
        eq({oe,noe},expected,"floating leg");
        repeat(2) begin eq(outp[2:0]&negp,0,"no cross conduction");tick;end
        eq({outp,negp},expected,"six-step vector");eq(dma[5],0,"COM one pulse");
      end
      #1 bkin=1;#1;eq({oe,noe,outp,negp},0,"stopped-clock six-step trip");
      bkin=0;repeat(4) tick;eq({oe,noe},0,"manual rearm required");
      $display("PASS six-step COM, floating phase, asynchronous shutdown");
      rst; put(CR2,5); put(CCER,5); put(CCM1,'h50); put(BDTR,'h8000); itr=1; tick; eq(outp,1,"CCUS trigger commit");
      rst; put(CR2,8); put(DIER,'h1e00); put(EGR,2); eq(dma,0,"CCDS masks compare"); put(EGR,1); eq(dma,30,"CCDS update");
      $display("PASS DT-03 BRK OUT COM LCK PWM T06.7");
    end
  endtask
