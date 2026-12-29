  task automatic input_tests;
    integer i,j,k,n,s,p,delay,shots,expected,code,width;
    begin
      rst; pins=1; repeat(4) tick; put(CCM1,1); put(CCER,1); repeat(5) tick;
      eq(dut.core_sr,0,"no initial edge"); put(CNT,'h80000001); put(EGR,2); put(CNT,21);
      ar=1; ra=CCR1; put(EGR,2); ar=0; eq(rd,'h80000001,"snapshot"); eq(dut.core_sr,2,"T06.5");
      rr=0; put(EGR,2); eq(rd,'h80000001,"snapshot held"); eq(dut.core_sr,'h202,"overcapture");
      rr=1; get(CCR1,21); eq(dut.core_sr,'h200,"OF sticky"); put(SR,0); eq(dut.core_sr,0,"OF clear");
      rst; put(ARR,1999); put(CCM1,'h0201); put(CCER,'h31); put(SMCR,'h54); put(CR1,1);
      repeat(8) tick;
      for(i=0;i<2;i++) begin pins=1; repeat(250) tick; pins=0; repeat(750) tick; end
      get(CCR1,1000); get(CCR2,250);
      for(j=0;j<4;j++) begin
        rst; put(CCM1,1+(j<<2)); put(CCER,1); put(DIER,512); shots=0;
        for(i=0;i<16;i++) begin
          if(i==1) put(EGR,3);
          pins=1; repeat(3) tick; eq(dma[1],((i+1)%(1<<j))==0,"capture phase"); shots=shots+dma[1];
          pins=0; repeat(3) tick;
        end
        eq(shots,16>>j,"I07");
      end
      // Scan all 48 filter settings at both edges of the guaranteed acceptance window.
      for(j=0;j<3;j++) for(code=0;code<16;code++) begin
        case(code) 0:n=1; 1:n=2; 2:n=4; 4,6,8,11,14:n=6; 10,13:n=5; default:n=8; endcase
        case(code) 0,1,2,3:s=1; 4,5:s=2<<j; 6,7:s=4<<j; 8,9:s=8<<j; 10,11,12:s=16<<j; default:s=32<<j; endcase
        rst; put(CR1,j<<8); put(CCM1,(code<<4)+1); put(CCER,1); put(DIER,512);
        repeat(n*s+3) tick;
        eq(dut.core_inputs_line_0_filter_valid,1,"baseline");
        for(k=0;k<3;k++) begin
          width=(k==0 ? (n-1)*s : n*s+k-1);
          pins=1; repeat(width) tick; pins=0; repeat(n*s+4) tick;
          eq(dut.core_sr[1],k!=0,"filter threshold"); put(SR,0);
        end
        pins=1; repeat(2) tick;
        p=dut.core_inputs_phase;
        expected=code==0 ? 1 : n*s-p%s+1;
        for(delay=1;delay<=expected;delay++) begin tick; eq(dma[1],delay==expected,"filter latency"); end
      end
      // Exhaust all 128 phases without perturbing the other inputs, check full divider fanout.
      rst; put(CR1,512); put(CCM1,'hf1f1); put(CCM2,'hf1f1); put(SMCR,'hf00);
      for(i=0;i<128;i++) begin
        p=dut.core_inputs_phase; store(CCM1,(i%2)?1:'hf1,1,0);
        eq(dut.core_inputs_phase,(p+1)%128,"I05 phase");
        eq({dut.core_inputs_line_1_filter_sample,dut.core_inputs_line_2_filter_sample,dut.core_inputs_line_3_filter_sample,dut.core_inputs_ef_sample},p==126 ? 15:0,"shared strobe");
      end
      rst; put(CCM1,'h101); put(SMCR,3); put(CR1,1); repeat(4) tick;
      pins=1; repeat(3) tick; pins=3; repeat(3) tick; pins=2; repeat(3) tick; pins=0; repeat(3) tick;
      eq(dut.core_cnt,4,"encoder forward"); pins=2; repeat(3) tick; eq(dut.core_cnt,3,"encoder reverse");
      pins=1; repeat(3) tick; eq(dut.core_cnt,3,"illegal pair"); pins=3; repeat(3) tick; eq(dut.core_cnt,4,"resync");
      rst; put(CCM1,'h301); put(CCER,'h11); put(CR2,128); put(SMCR,'h50); put(CR1,1); repeat(4) tick;
      pins=4; repeat(3) tick; eq(dut.core_sr[2:1],3,"Hall XOR and TRC");
      rst; put(CCM2,'h0102); put(CCER,'h1100); repeat(3) tick; pins=8; repeat(3) tick; eq(dut.core_sr[4:3],3,"TI4 cross");
      rst; put(SMCR,'h5200); put(CR1,1); repeat(8) tick;
      etr=1; repeat(6) tick; etr=0; repeat(6) tick; etr=1; tick; etr=0; repeat(8) tick;
      eq(dut.core_cnt,0,"ETF before ETPS"); etr=1; repeat(8) tick; eq(dut.core_cnt,1,"second qualified ETR");
      rst; put(SMCR,5); put(CR1,1); repeat(3) tick; itr=1; repeat(4) tick; itr=0; tick; eq(dut.core_cnt,4,"gate");
      // 16 subcycle phases. Widths 2.5/3.5/4.5 cycles straddle the N=4 threshold.
      rst; put(CCM1,'h21); put(CCER,1); repeat(8) tick;
      for(i=0;i<16;i++) for(j=2;j<=4;j++) begin
        put(SR,0);
        fork
          begin #((2*i+1)*halfPeriod/16.0); pins=1; #((2*j+1)*halfPeriod); pins=0; end
          begin repeat(16) tick; end
        join
        shots=0;
        for(k=0;k<8;k++) if((2*k+1)*16>2*i+1 && (2*k+1)*16<2*i+1+(2*j+1)*16) shots++;
        eq(dut.core_sr[1],shots>=4,"subcycle pulse acceptance");
      end
      // ITR0..3 drive external clock mode 1. MSM delays TRGO by a single cycle.
      for(i=0;i<4;i++) begin
        rst; put(SMCR,(i<<4)+7); put(CR1,1); itr=1<<i; repeat(4) tick; eq(dut.core_cnt,1,"ITR clock");
        itr=0; tick; itr=1<<i; tick; eq(dut.core_cnt,2,"ITR second edge");
      end
      rst; put(CR2,'h20); put(SMCR,'h80); put(EGR,1); eq(trgo,1,"MSM update"); tick; eq(trgo,0,"MSM pulse");
      rst; put(CCM1,1); put(CCER,11); put(DIER,512); repeat(3) tick;
      pins=1; repeat(3) tick; eq(dma[1],1,"both rising"); pins=0; repeat(3) tick; eq(dma[1],1,"both falling");
      $display("PASS I01-I08 T06.3/5 encoder ETR ITR phase scan");
    end
  endtask
