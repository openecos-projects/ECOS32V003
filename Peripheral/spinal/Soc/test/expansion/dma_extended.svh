    get(24,'h4008);
    for(i=32;i<40;i++) begin
      reset;beforeR=reads;beforeW=writes;
      case(i/2)
        16:n='h40020004;
        17:n='h40021004;
        18:n='h40022008;
        19:n=i[0]?'h40023008:'h40023014;
      endcase
      setup(0,1,n,RAM,i,i[0]?17:1);
      requests[i-32]=1;repeat(30) @(negedge clk);eq(reads,beforeR,"low alias");
      requests[i]=1;get(36,1<<(i-32));settle;get(CH+24,0);get(CH+4,0);
      eq(writes,beforeW+1,"high serial request");eq(history[beforeW],i[0]?n:RAM,"serial direction");
      requests=0;setup(0,1,'h40001004,RAM,i,i[0]?17:1);settle;get(CH+24,3);
    end
    for(i=40;i<=51;i++) begin
      reset;beforeW=writes;setup(0,1,RAM,RAM+64,i,'ha01);
      requests[i]=1;@(negedge clk);requests=0;settle;get(CH+24,0);get(CH+4,0);
      eq(writes,beforeW+1,"high timer pulse");
    end
    // Use DMAR at each extended timer. Each update produces three transfers.
    for(i=0;i<2;i++) begin
      reset;beforeW=writes;n=i==0?40:46;j=i==0?'h4002404c:'h4002504c;
      setup(0,3,j,RAM,'h200+n,'ha91);requests[n]=1;@(negedge clk);requests=0;settle;
      get(CH+4,0);get(CH+24,0);eq(writes,beforeW+3,"new DMAR grouping");
      for(integer k=0;k<3;k++) eq(history[beforeW+k],j,"DMAR fixed target");
    end
    for(i=52;i<64;i++) begin
      reset;beforeR=reads;setup(0,1,RAM,RAM+64,i,'ha01);settle;get(CH+24,3);eq(reads,beforeR,"reserved");
    end
    for(i=0;i<8;i++) begin
      reset;n=i<4?41+i:47+i-4;
      setup(0,1,(i<4?'h40024034:'h40025034)+4*(i%4),RAM,n,'ha09);
      lost[i+8]=1;@(negedge clk);lost=0;settle;get(CH+24,7);
    end
    reset;
    setup(0,2,'h40005008,RAM,3,1);setup(1,2,'h40005008,RAM,4,'h4011);
    setup(2,2,'h40022008,RAM,36,1);setup(3,2,'h40022008,RAM,37,'h4011);
    put(CH+64,0);settle;get(CH+96+24,6);get(12,3);get(CH+32+24,0);
    put(CH,0);settle;get(CH+32+24,6);
    $display("PASS DMA 32..51, high readback, reserved rejection, capture loss and SPI pair isolation");
