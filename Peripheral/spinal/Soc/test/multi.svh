// Default Soc only. GPIO16..18 TX->RX, 19..21 PWM, 22..25 SCK/CS0_n,
// 26..29 open-drain SCL/SDA. highIn feeds driven pads back to the MUX.
initial begin : multi_monitor
  integer tick, overlap, i, age, bitno;
  integer startTx[0:2], pwmLast[0:2], pwmEdges[0:2];
  integer spiEdges[0:1], sclRises[0:1];
  reg [9:0] frame[0:2];
  reg [39:0] prevPads, prevOe;
  reg [3:0] savedPull;
  wait(stage===61);
  savedPull=gpioHigh[13:10];
  gpioHigh[13:10]=4'hf;
  frame[0]={1'b1,8'h55,1'b0};
  frame[1]={1'b1,8'h33,1'b0};
  frame[2]={1'b1,8'h0f,1'b0};
  for(i=0;i<3;i++) begin
    startTx[i]=-1; pwmLast[i]=-1; pwmEdges[i]=0;
  end
  for(i=0;i<2;i++) begin spiEdges[i]=0; sclRises[i]=0; end
  tick=0; overlap=0;
  wait(stage===62);
  prevPads=allPads; prevOe=allOe;
  while(stage===62) begin
    @(negedge clk);
    if(allOe[25:16]!==10'h3ff || (^allPads[25:16])===1'bx)
      $fatal(1,"multi invalid TX/PWM/SPI pins at %0d",tick);
    for(i=0;i<3;i++) begin
      if(allPads[19+i]!=prevPads[19+i]) begin
        if(pwmLast[i]>=0 && tick-pwmLast[i]!=8*(i+1))
          $fatal(1,"GTIM%0d half-period %0d",i+1,tick-pwmLast[i]);
        pwmLast[i]=tick; pwmEdges[i]++;
      end
      if(startTx[i]<0 && !allPads[16+i]) startTx[i]=tick;
      if(startTx[i]>=0) begin
        age=tick-startTx[i]; bitno=age/(64+16*i);
        if(allPads[16+i] !== frame[i][bitno<10 ? bitno : 9])
          $fatal(1,"USART%0d waveform at cycle %0d",i+1,age);
      end
    end
    for(i=0;i<2;i++) begin
      if(!allPads[23+2*i]) begin
        if(prevPads[22+2*i]!=allPads[22+2*i]) spiEdges[i]++;
      end else if(allPads[22+2*i]!=(i==1)) $fatal(1,"SPI%0d CPOL",i+1);
      if(prevOe[26+2*i] && !allOe[26+2*i]) sclRises[i]++;
    end
    // Count only cycles inside both clock trains and all three UART frames.
    if(startTx[0]>=0 && tick-startTx[0]<640 &&
       startTx[1]>=0 && tick-startTx[1]<800 &&
       startTx[2]>=0 && tick-startTx[2]<960 &&
       spiEdges[0]>0 && spiEdges[0]<16 && spiEdges[1]>0 && spiEdges[1]<16 &&
       sclRises[0]>0 && sclRises[0]<9 && sclRises[1]>0 && sclRises[1]<9)
      overlap++;
    prevPads=allPads; prevOe=allOe; tick++;
  end
  if(stage!==63 || overlap<48 || dut.irq_sources[24:19]!==6'h3f)
    $fatal(1,"multi overlap=%0d IRQ[24:19]=%b",overlap,dut.irq_sources[24:19]);
  for(i=0;i<3;i++) begin
    if(pwmEdges[i]<4 || startTx[i]<0 || tick-startTx[i]<10*(64+16*i))
      $fatal(1,"incomplete GTIM/USART%0d",i+1);
  end
  for(i=0;i<2;i++) begin
    if(spiEdges[i]!=16 || sclRises[i]!=9)
      $fatal(1,"bus %0d SPI edges=%0d I2C clocks=%0d",i+1,spiEdges[i],sclRises[i]);
  end
  wait(stage===64);
  gpioHigh[13:10]=savedPull;
  if(dut.irq_sources[24:19]!==0) $fatal(1,"multi IRQ not cleared");
  $display("PASS multi GTIM/USART/SPI/I2C overlap=%0d cycles, IRQ 19..24, DMA USART2 RX",overlap);
end
