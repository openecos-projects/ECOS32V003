  task automatic boot;
    resetn=0;ar=0;rr=0;cfg=1;rt=`RT_PS;frames=0;crm=0;reads=0;size=2;burst=1;
    repeat(5) @(negedge clk);
    if({cs,sck,oe}!==6'b100000) $fatal(1,"unsafe reset pins");
    resetn=1;check_cfg();
  endtask
  initial begin
    qe=$test$plusargs("quad");resetn=1;#1;boot();
    configure(512,1);configure(256,1,3);
    fetch('hf0,16,0);fetch('h12c,1,0);fetch('h120000,1,0);
    fetch('ha100,16,145);fetch('hfffffc,1,0);fetch(0,1,0);
    if(reads!=5) $fatal(1,"unexpected read frames %0d",reads);
    for(integer width=0;width<=2;width++) begin
      exercise('h2400,16,width,0);exercise('h3000,256,width,1);
      for(integer beats=2;beats<=16;beats*=2) exercise('h4000+((beats-1)<<width),beats,width,2);
    end
    exercise(0,4,2,3,1);exercise(0,4,3,1,1);exercise('h1000000,1,2,1,1);
    size=2;burst=1;
    // While the first word is in flight, request 50 MHz late sampling.
    fork
      fetch('h110004,8,3);
      begin @(negedge cs);wait(dummyN==(qe?6:10));configure('h100);end
    join
    if(half_ns!=10) $fatal(1,"divider never changed");
    fetch('h222200,32,0);
    // Stall longer than a prefetch, change timing with SCK parked and CS low.
    fork
      fetch('h123400,3,160);
      begin @(negedge cs);do @(negedge clk);while(!rv);repeat(90) @(negedge clk);
        if(cs || sck) $fatal(1,"expected parked read cs=%b sck=%b edges=%d rv=%b half=%d",cs,sck,edges,rv,half_ns);configure('h101);
      end
    join
    wait(cs || half_ns==20);
    rt=23000;fetch('hab0100,8,0); // 25 MHz + one tick, beyond rising-edge aperture
    configure(0);wait(cs);rt=5000;fetch('h2000,8,0); // early 50 MHz
    // Negative control. At sys/2 with early sampling, the delayed peer still
    // presents the previous group. The first group is the dummy zero.
    rt=`RT_PS;
    @(negedge clk);addr=32'h20004000;len=0;ar=1;
    do @(posedge clk);while(!arr);
    @(negedge clk);ar=0;while(!rv) @(negedge clk);
    begin : check_early
      reg [31:0] wire_order;
      wire_order={octet('h4000),octet('h4001),octet('h4002),octet('h4003)} >> (qe?4:1);
      if({resp,last,rd}!=={3'b001,wire_order[7:0],wire_order[15:8],wire_order[23:16],wire_order[31:24]})
        $fatal(1,"expected stale DQ at 50 MHz early sample, got %h",rd);
    end
    rr=1;@(negedge clk);rr=0;
    configure(2);wait(cs);fetch('h3000,4,0);
    @(posedge sck);#2;boot(); // active frame interrupted, safe timing restored
    fetch('h510000,4,0);
    boot();configure('h100); // even a write during FF must leave all init frames safe
    fetch('h810000,4,0);
    if(half_ns!=10) $fatal(1,"pending init write");
    $display("PASS MPW QE=%0d RT=%0dps data_only=%0d",qe,`RT_PS,$test$plusargs("data_only"));$finish;
  end
  initial #5000000 $fatal(1,"timeout");
