  task automatic collision_tests;
    integer i,j,expected,base;
    begin
      // Independent PWM inputs, equal delay on both branches; hardware capture before reset.
      for(i=0;i<4;i++) begin
        rst; put(CCM1,1); put(CCER,1); put(ARR,99); put(SMCR,'h54);
        put(CR1,i==0 ? 0 : i==2 ? 17 : 1); put(CNT,i==1 ? 97 : 50);
        pins=1; tick; tick;
        if(i==3) put(CNT,123); else tick;
        expected=i==0 ? 50 : i==1 ? 0 : i==2 ? 47 : 52;
        eq(dut.core_channels_0_captured,expected,"T06.3 capture point");
        eq(dut.core_cnt,i==3 ? 123 : i==2 ? 99 : 0,"T06.3 final CNT");
      end
      rst; put(ARR,1); put(CR1,'h81); tick; put(ARR,7);
      eq(dut.core_period_active,1,"UEV simultaneous ARR"); tick; tick; eq(dut.core_period_active,7,"next UEV");
      rst; put(CCR1,'h80000001); put(CNT,'h80000000); put(CR1,1); tick; eq(dut.core_sr[1],1,"full-width match");
      rst; put(CCR1,500); put(CR1,1); put(CNT,499); put(CNT,500); eq(dut.core_sr[1],0,"write no compare");
      rst; put(CCM1,1); put(CCER,1); repeat(3) tick; pins=1; tick; tick; store(SR,0,1,0);
      eq(dut.core_sr[1],1,"W0C loses to capture"); pins=0; repeat(3) tick; pins=1; repeat(2) tick;
      put(CCER,0); eq(dut.core_sr[9],0,"disable cancels concurrent capture");
      rst; put(ARR,3); put(CCR1,2); put(CCM1,'h68); put(CCER,5); put(CR2,'h21); put(CR1,'h81);
      put(BDTR,'hb000); put(DT,3); put(EGR,'h21); put(CCM1,'h58); put(CCR1,3);
      bkin=1; #1; put(EGR,'h21); eq(oe,0,"break at expiry"); eq(dut.core_channels_0_compare_active,3,"CCR transfer under break");
      for(i=1;i<=8;i++) begin tick; eq(dut.core_cnt,i%4,"CNT under break"); eq(trgo,i%4==3,"TRGO under break"); end
      bkin=0; put(BDTR,'hb000); eq(dut.core_bdtr[15],0,"recovery stage 1"); tick;
      put(BDTR,'hb000); repeat(2) tick; eq(outp,0,"full recovery delay"); tick; eq(outp,1,"new COM control");
      rst; put(ARR,1); put(CR1,1); put(BDTR,'hf000); bkin=1; #1; bkin=0;
      put(EGR,1); eq(dut.core_bdtr[15],0,"AOE blocked first"); put(EGR,1); eq(dut.core_bdtr[15],0,"AOE blocked second");
      put(EGR,1); eq(dut.core_bdtr[15],1,"AOE first permitted UEV");
      rst; put(DT,'h1234); store(DT,'habcd,1,0); get(DT,'h12cd); store(DT,'hab00,2,0); get(DT,'habcd);
      // All byte lanes against a software merge model, including zero and discontiguous masks.
      base=0;
      for(i=0;i<256;i++) begin
        expected=$urandom;
        for(j=0;j<4;j++) if(i[j]) base[j*8+:8]=expected[j*8+:8];
        store(CNT,expected,i[3:0],0); get(CNT,base);
      end
      $display("PASS simultaneous update/capture/COM/break and WSTRB");
    end
  endtask
