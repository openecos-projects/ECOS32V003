`timescale 1ns/1ps
// Byte-addressed SPI NOR peer. Writes take effect only at CS release with WEL set.
module nor_tb;
  localparam BASE=32'h4000e000, KEY=32'h46534c48;
  bit clk,resetn,isp=1,aw,w,br,ar,rr,xar,xrr;
  bit [31:0] wa,wd,ra,xa;
  bit [3:0] st;
  wire awr,wr,bv,arr,rv,xarr,xrv,cs,sck;
  wire [1:0] bresp,rresp,xresp;
  wire [31:0] rd,xrd;
  wire [3:0] dq,oe;
  bit [3:0] di;
`ifdef RT_PS
  wire [3:0] delayed;
  assign #(`RT_PS/1000.0) delayed=di;
`else
  wire [3:0] delayed=di;
`endif
  always #(500.0/`MHZ) clk=!clk;
  AxiFlash dut(.clk(clk),
`ifdef FLASH_STANDALONE
    .resetn(resetn),
`else
    .systemResetn(resetn),
`endif
    .isp(isp),.dio_sck_i(1'b0),.dio_csn_i(1'b1),
    .dio_dio_i(delayed),.dio_dio_o(dq),.dio_dio_oen(oe),.dio_csn_o(cs),.dio_sck_o(sck),
    .axi_ar_valid(xar),.axi_ar_ready(xarr),.axi_ar_payload_addr(xa),.axi_ar_payload_id(1'b0),
    .axi_ar_payload_size(3'd2),.axi_ar_payload_len(8'b0),.axi_ar_payload_burst(2'b01),
    .axi_r_ready(xrr),.axi_r_valid(xrv),.axi_r_payload_resp(xresp),.axi_r_payload_data(xrd),
    .axi_aw_valid(1'b0),.axi_aw_payload_addr(0),.axi_aw_payload_id(1'b0),.axi_aw_payload_size(3'd2),
    .axi_aw_payload_len(8'b0),.axi_aw_payload_burst(2'b01),.axi_w_valid(1'b0),.axi_w_payload_data(0),
    .axi_w_payload_strb(4'hf),.axi_w_payload_last(1'b1),.axi_b_ready(1'b1),
    .ctrl_aw_valid(aw),.ctrl_aw_ready(awr),.ctrl_aw_payload_addr(wa),.ctrl_aw_payload_prot(3'b0),
    .ctrl_w_valid(w),.ctrl_w_ready(wr),.ctrl_w_payload_data(wd),.ctrl_w_payload_strb(st),
    .ctrl_b_valid(bv),.ctrl_b_ready(br),.ctrl_b_payload_resp(bresp),
    .ctrl_ar_valid(ar),.ctrl_ar_ready(arr),.ctrl_ar_payload_addr(ra),.ctrl_ar_payload_prot(3'b0),
    .ctrl_r_valid(rv),.ctrl_r_ready(rr),.ctrl_r_payload_data(rd),.ctrl_r_payload_resp(rresp));
  reg [7:0] mem[0:8191],bufpage[0:255];
  reg [31:0] bits;
  reg [7:0] op;
  reg [23:0] addr;
  integer n,frames=0,polls=0,programs=0,erases=0,order=0,k;
  bit wel,deny,qe,stuck,asleep;
  integer wakeups=0, probes=0;
  time woke;
  localparam [31:0] SFDP=32'h53464450; // bits on wire: 'S','F','D','P'
  time lastEdge,releaseAt;
  always @(negedge cs) if(resetn) begin
    if(isp && frames && $time-releaseAt<100) $fatal(1,"short CS high");
    n=0; bits=0; op=0; addr=0; frames++; lastEdge=0;
  end
  always @(posedge sck) if(!cs && resetn) begin
    if(isp && lastEdge && $time-lastEdge<40) $fatal(1,"SCK too fast");
    lastEdge=$time;
    if(n<8 && oe!==1 && {oe,dq}!==8'hff) $fatal(1,"bad opcode OE");
    bits={bits[30:0],dq[0]}; n++;
    if(n==8) op=bits[7:0];
    if(n==32) addr=bits[23:0];
    if(op==2 && n>32 && n%8==0) begin
      if(n>2080 || oe!==1) $fatal(1,"bad page length/OE");
      bufpage[(n-32)/8-1]=bits[7:0];
    end
    // Drive MISO ahead of next rising edge for divided SPI. Full-rate XIP
    // captures on the system edge after SCK rises, before the next bit.
  end
  always @(negedge sck or posedge cs) begin
    di=0;
    if(!cs) begin
      if(op==8'h9f && n>=8 && n<32) di[1]=(24'hef4018>>(31-n))&1;
      if(op==5 && n>=8 && n<16) di[1]=({wel,polls!=0}>>(15-n))&1;
      if(op==8'h35 && n==14) di[1]=qe;
      if(op==8'h5a && n>=40 && n<72) di[1]=SFDP[71-n];
      if(op==3 && n>=32 && n<64) di[1]=mem[addr+(n-32)/8][7-(n%8)];
      if(op==11 && n>=40) di[1]=mem[addr+(n-40)/8][7-(n%8)];
    end
  end
  always @(posedge cs) if(resetn) begin
    releaseAt=$time;
    if(!isp && (polls || asleep) && op!=5 && op!=8'hab && op!=8'hff) $fatal(1,"busy/sleeping NOR command %h",op);
    case(op)
      8'hab:begin if(n!=8) $fatal(1,"wake frame");asleep=0;woke=$time;wakeups++;end
      8'h5a:begin if(n!=72 || addr!=0) $fatal(1,"SFDP framing");probes++;end
      6:begin if(n!=8 || !isp) $fatal(1,"unsafe WREN"); wel=!deny; end
      5:begin if(!isp && $time-woke<5000) $fatal(1,"wake delay");if(n!=16) $fatal(1,"bad status"); if(polls && !stuck) polls--; end
      8'h20:begin
        if(!wel || n!=32 || addr[11:0]!=0 || !isp) $fatal(1,"bad erase");
        for(integer i=0;i<4096;i++) mem[addr+i]=255;
        wel=0; polls=2; erases++;
      end
      2:begin
        if(!wel || !isp || n<=32 || n%8 || addr[7:0]+(n-32)/8>256) $fatal(1,"bad PP");
        for(integer i=0;i<(n-32)/8;i++) mem[addr+i]=mem[addr+i]&bufpage[i];
        wel=0; polls=2; programs++;
      end
      3:if(n!=64) $fatal(1,"bad read");
      8'h9f:if(n!=32) $fatal(1,"bad ID");
      8'h35,8'hff,8'h66,8'h99,8'h0b:;
      default:$fatal(1,"unexpected opcode %h n=%d",op,n);
    endcase
  end
  task automatic tick; @(posedge clk); #1; endtask
  task automatic put(input integer off,value,input bit err=0,input [3:0] mask=15);
    wa=BASE+off; wd=value; st=mask;
    if(!awr || !wr) $fatal(1,"not ready");
    if(order%2) begin aw=1;tick();aw=0;tick();w=1;tick();w=0; end
    else begin w=1;tick();w=0;tick();aw=1;tick();aw=0; end
    order++; tick();
    repeat(3) begin if({bv,bresp,awr,wr}!=={1'b1,err,3'b000}) $fatal(1,"write %h %h resp=%b",off,value,bresp);tick();end
    br=1;tick();br=0;
  endtask
  task automatic get(input integer off,output reg [31:0] data);
    ra=BASE+off;ar=1;tick();ar=0;data=rd;
    repeat(2) begin if({rv,rresp,rd}!=={3'b100,data}) $fatal(1,"R hold");tick();end
    rr=1;tick();rr=0;
  endtask
  reg [31:0] value;
  task automatic done(input integer code=0);
    do get(0,value); while(value[0]);
    if(value[4:1]!=={code[2:0],1'b1} || !cs || polls) $fatal(1,"completion %h",value);
  endtask
  task automatic fetch(input integer a,expected,input integer resp=0);
    xa=32'h20000000+a; xar=1; while(!xarr) tick(); tick(); xar=0;
    while(!xrv) tick();
    repeat(4) begin if({xrv,xresp,xrd}!=={1'b1,resp[1:0],expected}) $fatal(1,"XIP %h got %h",a,xrd); tick();end
    xrr=1;tick();xrr=0;
  endtask
  initial begin
    for(k=0;k<8192;k++) mem[k]=0;
    resetn=1; #1 resetn=0; repeat(4) tick(); resetn=1; repeat(3200) tick();
    fetch(0,0,2);
    put(32,256,1); // ISP must never change XIP timing.
    put(20,2,1); put(0,KEY,1,1); put(4,1); put(0,KEY); put(20,32,1);
    put(4,32'h01000000,1); put(8,257,1); put(8,0); put(12,1,1);
    put(0,KEY); put(20,2,1); put(4,32'hfffffd); put(20,3,1);
    put(20,32'h01000002,1); put(20,8'hc7,1); put(24,7,1); put(5,2,1);
    put(4,252); put(8,5); put(12,1); put(12,2); put(0,KEY); put(20,2,1);
    if(frames) $fatal(1,"unexpected traffic");
    put(20,255);done(); if(op!==8'hff || n!=8) $fatal(1,"CRM escape");
    put(20,'hab);done();put(4,0);put(20,'h5a);done();get(16,value);
    if(value!==32'h50444653 || probes!=1) $fatal(1,"SFDP endian %h",value);
    put(20,159); done(); get(16,value); if(value!==24'hef4018) $fatal(1,"JEDEC %h",value);
    put(4,0); deny=1; put(0,KEY);put(20,32);done(1);deny=0;
    put(20,32,1); put(0,KEY);put(20,32);put(4,4096,1);put(20,32,1);done();
    if(erases!=1 || mem[4095]!=255 || mem[4096]!=0) $fatal(1,"sector extent");
    put(8,256); put(12,32'h11223344); put(0,KEY);put(20,2,1);
    for(k=1;k<64;k++) put(12,k); put(12,1,1);put(0,KEY);put(20,2);done();
    if(mem[0]!==8'h44 || mem[3]!==8'h11 || mem[252]!==63 || programs!=1) $fatal(1,"page contents");
    put(20,3);done();get(16,value);if(value!==32'h11223344) $fatal(1,"readback %h",value);
    for(k=1;k<64;k++) begin
      if({mem[4*k+3],mem[4*k+2],mem[4*k+1],mem[4*k]}!==k) $fatal(1,"word %d",k);
    end
    put(4,32'h1fc);put(8,4);put(12,32'hfedcba98);put(0,KEY);put(20,2);done();
    if(mem[511]!==8'hfe || mem[256]!==255) $fatal(1,"last word or page wrap");
    for(k=1;k<=3;k++) begin
      put(4,256+4*k);put(8,k);put(12,32'hcafebabe,1,0);put(12,32'hcafebabe);put(0,KEY);put(20,2);done();
      if(mem[256+4*k]!==8'hbe || mem[256+5*k]!==255 ||
         (k>=2 && mem[257+4*k]!==8'hba) || (k==3 && mem[258+4*k]!==8'hfe)) $fatal(1,"tail %d",k);
    end
    // Freeze WIP and fast-forward the timeout only after the erase was issued.
    stuck=1; put(4,4096);put(0,KEY);put(20,32);wait(erases==2);repeat(200) tick();
    if(!polls) $fatal(1,"missing WIP");
    force dut.`DEADLINE=0;
    do get(0,value); while(value[0]);
    if(value[4:1]!==5 || !cs) $fatal(1,"timeout status %h",value);
    release dut.`DEADLINE; stuck=0; polls=0;
    // Reset after the external device accepted PP. Its WIP survives MCU reset.
    put(4,4096);put(8,4);put(12,32'h13579bdf);put(0,KEY);put(20,2);
    wait(programs==6);tick();if(!polls) $fatal(1,"missing active PP");
    resetn=0; isp=0; repeat(4) tick();resetn=1;tick();put(0,KEY,1);put(20,159,1);
    fetch(4096,32'h13579bdf);if(polls!=0) $fatal(1,"PP not drained");
    resetn=0;isp=1;repeat(4) tick();resetn=1;repeat(20) tick();
    put(4,4096);put(0,KEY);put(20,32);wait(erases==3);tick();
    resetn=0;isp=0;repeat(4) tick();resetn=1;fetch(4096,-1);
    // A missing device reads all ones. Skip only the long poll counter.
    resetn=0;repeat(4) tick();polls=1;stuck=1;resetn=1;
    wait(op==5 && n==12);force dut.core_driver_fsm_polls='1;
    fetch(0,0,2);release dut.core_driver_fsm_polls;
    k=frames;repeat(64) tick();if(!cs || frames!=k) $fatal(1,"timeout traffic");
    resetn=0;isp=1;repeat(4) tick();resetn=1;repeat(12) tick();get(0,value);
    if(value!=64 || !cs) $fatal(1,"ISP isolation after timeout");
    resetn=0;isp=0;polls=0;stuck=0;asleep=1;repeat(4) tick();resetn=1;
    $display("PASS MCU reset during PP/erase WIP, bounded busy and BOOT0 recovery");
    fetch(0,32'h11223344);fetch(4,1);fetch(4,1);fetch(252,63);
    if(asleep || wakeups!=5) $fatal(1,"wake count %d",wakeups);
    $display("PASS NOR %0d MHz: lock, WEL, BUSY, forced deadline, erase, 256+tails, offset readback, QE=0 XIP",`MHZ);$finish;
  end
  initial #2000000 $fatal(1,"timeout");
endmodule
