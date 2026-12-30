  // Independent pin monitor. Decode on SCK rising edges and launch the NEXT
  // bit/nibble only on falling edges, with transport delay to the DUT pads.
  localparam [31:0] TIMING=32'h4000e020;
  bit aw,w,cr,qe;
  bit [31:0] wd;
  bit [3:0] mask;
  wire awr,wr,bv,crr,cv;
  wire [1:0] br,cp;
  wire [31:0] cd;
  integer cfg=1,half_ns,word_cycles,rt=`RT_PS;
  time rise_at,fall_at;
  AxiFlash dut(.clk(clk),.resetn(resetn),.isp(1'b0),.dio_sck_i(1'b0),.dio_csn_i(1'b1),
    .dio_dio_i(di),.dio_dio_o(dq),.dio_dio_oen(oe),.dio_csn_o(cs),.dio_sck_o(sck),
    .axi_ar_valid(ar),.axi_ar_ready(arr),.axi_ar_payload_addr(addr),.axi_ar_payload_id(1'b1),
    .axi_ar_payload_size(size),.axi_ar_payload_len(len),.axi_ar_payload_burst(burst),
    .axi_r_ready(rr),.axi_r_valid(rv),.axi_r_payload_resp(resp),.axi_r_payload_data(rd),
    .axi_r_payload_id(id),.axi_r_payload_last(last),
    .axi_aw_valid(1'b0),.axi_w_valid(1'b0),.axi_b_ready(1'b1),
    .ctrl_aw_valid(aw),.ctrl_aw_ready(awr),.ctrl_aw_payload_addr(TIMING),.ctrl_aw_payload_prot(3'd0),
    .ctrl_w_valid(w),.ctrl_w_ready(wr),.ctrl_w_payload_data(wd),.ctrl_w_payload_strb(mask),
    .ctrl_b_valid(bv),.ctrl_b_payload_resp(br),.ctrl_b_ready(1'b1),
    .ctrl_ar_valid(cr),.ctrl_ar_ready(crr),.ctrl_ar_payload_addr(TIMING),.ctrl_ar_payload_prot(3'd0),
    .ctrl_r_valid(cv),.ctrl_r_payload_data(cd),.ctrl_r_payload_resp(cp),.ctrl_r_ready(1'b1));

  task automatic check_cfg;
    @(negedge clk);cr=1;
    @(posedge clk);if(!crr) $fatal(1,"ctrl AR");
    @(negedge clk);cr=0;
    if({cv,cp,cd}!=={3'b100,cfg}) $fatal(1,"TIMING read %h expected %h",cd,cfg);
  endtask
  task automatic configure(input integer value,input bit err=0,input [3:0] lanes=15);
    @(negedge clk);aw=1;w=1;wd=value;mask=lanes;
    @(posedge clk);if(!awr || !wr) $fatal(1,"ctrl AW/W");
    @(negedge clk);aw=0;w=0;
    @(negedge clk);
    if({bv,br}!=={1'b1,err,1'b0}) $fatal(1,"TIMING write %h resp %b",value,br);
    if(!err) cfg=value;
    check_cfg();
  endtask
  always @(negedge cs) if(resetn) begin
    if(sck!==0) $fatal(1,"CS asserted with SCK high");
    frames++;edges=0;cmd=0;header=0;quadN=0;dummyN=0;fall_at=0;
    half_ns=frames<=6 ? 20 : 10*(1+cfg[7:0]);
    word_cycles=(qe?8:32)*2*half_ns/10;
  end
  always @(posedge cs) if(resetn && frames) begin
    if(sck!==0 || oe!==0) $fatal(1,"CS release");
    if(frames<=6 && edges!=((frames==3 || frames==6)?16:8)) $fatal(1,"init length");
    if(frames>6 && (dummyN<=(qe?4:8) || (dummyN-(qe?4:8))%(qe?8:32))) $fatal(1,"partial data word %d",dummyN);
  end
  always @(posedge sck) if(resetn) begin
    if(cs || (fall_at && $time-fall_at<half_ns)) $fatal(1,"SCK low interval");
    rise_at=$time;edges++;
    if(frames==1) begin
      if({oe,dq}!==8'hff) $fatal(1,"CRM escape");
    end else if(!crm && edges<=8) begin
      if(oe!==1) $fatal(1,"opcode direction");
      cmd={cmd[6:0],dq[0]};
      if(edges==8) case(frames)
        2:if(cmd!==8'hab) $fatal(1,"wake");
        3:if(cmd!==8'h05) $fatal(1,"busy");
        4:if(cmd!==8'h66) $fatal(1,"reset enable");
        5:if(cmd!==8'h99) $fatal(1,"reset");
        6:if(cmd!==8'h35) $fatal(1,"QE read");
        default:if(cmd!==(qe?8'heb:8'h0b)) $fatal(1,"QE=%b opcode %h",qe,cmd);
      endcase
    end else if(frames<=6) begin
      if(oe!==1) $fatal(1,"status contention");
    end else if(quadN<(qe?8:24)) begin
      if(oe!==(qe?4'hf:4'h1)) $fatal(1,"address direction");
      header=qe?{header[27:0],dq}:{header[30:0],dq[0]};quadN++;
      if(quadN==(qe?8:24)) begin
        if(qe && header[7:0]!==8'ha0) $fatal(1,"mode");
        reads++;crm=qe;
      end
    end else begin
      if(oe!==0) $fatal(1,"DQ not released");
      dummyN++;
    end
  end
  always @(negedge sck) if(resetn && !cs) begin : launch
    integer i;
    reg [3:0] next_dq;
    fall_at=$time;
    if($time-rise_at!=half_ns) $fatal(1,"SCK high %0t expected %d ns frame %d",$time-rise_at,half_ns,frames);
    next_dq=0;
    if(frames==6 && edges==14) next_dq[1]=qe;
    if(frames>6) begin
      i=dummyN-(qe?4:8);
      if(i>=0 && qe) next_dq=octet(header[31:8]+i/2) >> (i%2?0:4);
      if(i>=0 && !qe) next_dq[1]=octet(header[23:0]+i/8) >> (7-i%8);
    end
    di <= #((frames<=6 && $test$plusargs("data_only") ? 5000 : rt)/1000.0) next_dq;
  end
