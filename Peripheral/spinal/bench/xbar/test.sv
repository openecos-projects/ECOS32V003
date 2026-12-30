`timescale 1ns/1ps
module tb;
  localparam M=`HOSTS, S=`TARGETS;
`ifdef PRODUCTION
  localparam BANK1=32'h10002000;
`else
  localparam BANK1=32'h10000800;
`endif
  localparam SECOND=BANK1+256;
  bit clk, resetn, stallFlash, noisy, checkRR;
  always #5 clk=!clk;
  `include "pins.svh"
  integer cycle=0, grants=0, turn=-1, writeGrants=0, wturn=-1;
  always @(posedge clk) begin
    cycle<=cycle+1;
    if(cycle>80000) $fatal(1,"timeout");
`ifndef CONNECTED
    if(checkRR && s_ar_valid[0] && s_ar_ready[0]) begin
      if(turn==s_ar_id[0]) $fatal(1,"read order");
      turn=s_ar_id[0]; grants++;
    end
    if(checkRR && s_aw_valid[0] && s_aw_ready[0]) begin
      if(wturn==s_aw_id[0]) $fatal(1,"write order");
      wturn=s_aw_id[0]; writeGrants++;
    end
`endif
  end
`ifdef PRODUCTION
  // A downstream stall must never expose the next response or switch owners.
  for(genvar h=0;h<M;h++) begin: response_guard
    bit heldR,heldB;
    reg [34:0] rSnapshot;
    reg [1:0] bSnapshot;
    integer waitRead=0,waitWrite=0;
    always @(posedge clk) if(resetn) begin
      if(heldR && {m_r_valid[h],m_r_data[h],m_r_resp[h],m_r_last[h]}!=={1'b1,rSnapshot}) $fatal(1,"R stalled host %d old=%h/%b/%b now=%b %h/%b/%b",h,rSnapshot[34:3],rSnapshot[2:1],rSnapshot[0],m_r_valid[h],m_r_data[h],m_r_resp[h],m_r_last[h]);
      if(m_r_valid[h] && m_r_resp[h]==3 && m_r_data[h]!==0) $fatal(1,"DECERR data host %d",h);
      if(heldB && {m_b_valid[h],m_b_resp[h]}!=={1'b1,bSnapshot}) $fatal(1,"B stalled host %d",h);
      heldR<=m_r_valid[h]&&!m_r_ready[h];heldB<=m_b_valid[h]&&!m_b_ready[h];
      rSnapshot<={m_r_data[h],m_r_resp[h],m_r_last[h]};bSnapshot<=m_b_resp[h];
      waitRead<=m_ar_valid[h]&&!m_ar_ready[h]?waitRead+1:0;
      waitWrite<=m_aw_valid[h]&&!m_aw_ready[h]?waitWrite+1:0;
      if(noisy && (waitRead>256 || waitWrite>256)) $fatal(1,"bounded peer starvation host %d",h);
    end
  end
`endif
  function automatic integer region(input [31:0] addr);
    case(addr[31:28])
`ifdef PRODUCTION
      1:region=addr>=BANK1?3:0;
      2:region=1; 4:region=2; default:region=-1;
`else
      1:region=addr>=BANK1?4:0;
      2:region=1; 3:region=2; 4:region=3; default:region=-1;
`endif
    endcase
  endfunction
`ifndef CONNECTED
  // Each target permits one read and one write at a time. Encode address and initiator in data.
  for(genvar i=0;i<S;i++) begin: targets
    bit reading,writing,bvalid,rid,wid,writeError;
    reg [31:0] raddr,waddr;
    reg [7:0] left,remaining;
    assign s_ar_ready[i]=!reading && (!noisy || (cycle+i)%5!=0);
    assign s_r_valid[i]=reading && !(stallFlash && i==1);
    assign s_r_data[i]=raddr;
    assign s_r_id[i]=rid;
    assign s_r_resp[i]=raddr[9]?2:0;
    assign s_r_last[i]=left==0;
    assign s_aw_ready[i]=!writing && !bvalid && (!noisy || (cycle+i)%3!=0);
    assign s_w_ready[i]=writing && (!noisy || (cycle+i)%4!=0);
    assign s_b_valid[i]=bvalid;
    assign s_b_id[i]=wid;
    assign s_b_resp[i]=writeError?2:0;
    always @(posedge clk) if(resetn) begin
      if(s_ar_valid[i] && s_ar_ready[i]) begin
        if(region(s_ar_addr[i])!=i || s_ar_id[i]!==s_ar_addr[i][8]) $fatal(1,"AR routing");
        reading<=1; raddr<=s_ar_addr[i]; left<=s_ar_len[i]; rid<=s_ar_id[i];
      end
      if(s_r_valid[i] && s_r_ready[i]) begin
        reading<=left!=0; left<=left-1; raddr<=raddr+4;
      end
      if(s_aw_valid[i] && s_aw_ready[i]) begin
        if(region(s_aw_addr[i])!=i || s_aw_id[i]!==s_aw_addr[i][8]) $fatal(1,"AW routing");
        writing<=1; writeError<=s_aw_addr[i][9]; waddr<=s_aw_addr[i]; remaining<=s_aw_len[i]; wid<=s_aw_id[i];
      end
      if(s_w_valid[i] && s_w_ready[i]) begin
        if(s_w_data[i]!==waddr || s_w_last[i]!== (remaining==0) || s_w_strb[i]!==15) $fatal(1,"W data/last %h expected %h",s_w_data[i],waddr);
        remaining<=remaining-1; waddr<=waddr+4;
        if(remaining==0) begin writing<=0; bvalid<=1; end
      end
      if(s_b_valid[i] && s_b_ready[i]) bvalid<=0;
    end
  end
`endif
  function automatic [1:0] expectedResp(input [31:0] addr);
`ifdef CONNECTED
    expectedResp=0;
`else
    expectedResp=region(addr)<0 ? 3 : addr[9]?2:0;
`endif
  endfunction
  task automatic rd(input integer j,input [31:0] addr,input integer beats);
    integer b;
    reg [1:0] resp;
    begin
      resp=expectedResp(addr);
      m_ar_valid[j]=1; m_ar_addr[j]=addr; m_ar_len[j]=beats-1;
      do @(posedge clk); while(m_ar_ready[j]!==1);
      @(negedge clk); m_ar_valid[j]=0;
      for(b=0;b<beats;b++) begin
        if(noisy) repeat($urandom_range(3)) @(negedge clk);
        m_r_ready[j]=1;
        do @(posedge clk); while(m_r_valid[j]!==1);
        if(m_r_resp[j]!==resp || m_r_last[j]!==(b==beats-1) || (resp!=3 && m_r_data[j]!==addr+4*b)) $fatal(1,"read %h beat %0d",addr,b);
        @(negedge clk); m_r_ready[j]=0;
      end
    end
  endtask
  task automatic wr(input integer j,input [31:0] addr,input integer beats);
    integer b;
    reg [1:0] resp;
    begin
      resp=expectedResp(addr);
      fork
        begin
          if(noisy) repeat($urandom_range(3)) @(negedge clk);
          m_aw_valid[j]=1; m_aw_addr[j]=addr; m_aw_len[j]=beats-1;
          do @(posedge clk); while(m_aw_ready[j]!==1);
          @(negedge clk); m_aw_valid[j]=0;
        end
        begin
          for(b=0;b<beats;b++) begin
            if(noisy) repeat($urandom_range(3)) @(negedge clk);
            m_w_valid[j]=1; m_w_data[j]=addr+4*b; m_w_last[j]=b==beats-1;
            do @(posedge clk); while(m_w_ready[j]!==1);
            @(negedge clk); m_w_valid[j]=0;
          end
        end
      join
      if(noisy) repeat($urandom_range(3)) @(negedge clk);
      m_b_ready[j]=1;
      do @(posedge clk); while(m_b_valid[j]!==1);
      if(m_b_resp[j]!==resp) $fatal(1,"write response addr=%h got=%b expected=%b",addr,m_b_resp[j],resp);
      @(negedge clk); m_b_ready[j]=0;
    end
  endtask
  task automatic stress(input integer j,input bit write);
    integer n,offset;
    reg [31:0] address;
    begin
      for(n=0;n<1024;n++) begin
        offset=(n%8)*32+256*j;
        case(n%7)
          0:address='h10000000; 1:address='h20000000; 2:address='h30000000;
          3:address='h40000000; 4:address=BANK1; 5:address='hf0000000; 6:address='h10000200;
        endcase
        if(write) wr(j,address+offset,1+n%8); else rd(j,address+offset,1+n%8);
      end
    end
  endtask
  integer start,j;
  initial begin
    for(j=0;j<M;j++) begin
      m_ar_valid[j]=0; m_aw_valid[j]=0; m_w_valid[j]=0; m_b_ready[j]=0; m_r_ready[j]=0;
      m_ar_size[j]=2; m_aw_size[j]=2; m_ar_burst[j]=1; m_aw_burst[j]=1; m_w_strb[j]=15;
    end
    resetn=1; #1 resetn=0;
    repeat(4) @(negedge clk); resetn=1;
`ifdef CONNECTED
    // The data pattern equals the target address. Opposite initiators read it back.
    fork wr(0,'h10000000,16); wr(1,SECOND,16); join
    fork rd(1,'h10000000,16); rd(0,SECOND,16); join
    start=cycle;
    fork repeat(32) rd(0,'h10000000,1); repeat(32) rd(1,SECOND,1); join
    $write("SRAM 64 reads split=%0d ",cycle-start);
    start=cycle;
    fork repeat(32) rd(0,'h10000000,1); repeat(32) rd(1,'h10000004,1); join
    $display("same=%0d",cycle-start);
    start=cycle;
    fork repeat(8) rd(0,'h10000000,16); repeat(8) rd(1,SECOND,16); join
    $write("SRAM 16 bursts x16 split=%0d ",cycle-start);
    start=cycle;
    fork repeat(8) rd(0,'h10000000,16); repeat(8) rd(1,'h10000000,16); join
    $display("same=%0d",cycle-start);
    start=cycle;
    fork repeat(32) wr(0,'h10000000,1); repeat(32) wr(1,SECOND,1); join
    $write("SRAM 64 writes split=%0d ",cycle-start);
    start=cycle;
    fork repeat(32) wr(0,'h10000000,1); repeat(32) wr(1,'h10000100,1); join
    $display("same=%0d",cycle-start);
`ifdef PRODUCTION
    wr(0,'h100007fc,2); rd(1,'h100007fc,2);
    wr(1,'h10001ffc,1); rd(0,'h10001ffc,1);
    wr(0,BANK1,1); rd(1,BANK1,1);
    wr(1,'h10004ffc,1); rd(0,'h10004ffc,1);
`else
    // A legal 4 KiB AXI page may contain two 2 KiB banks. Observe the boundary explicitly.
    m_ar_valid[0]=1; m_ar_addr[0]='h100007fc; m_ar_len[0]=1;
    do @(posedge clk); while(!m_ar_ready[0]);
    @(negedge clk); m_ar_valid[0]=0; m_r_ready[0]=1;
    do @(posedge clk); while(!m_r_valid[0]);
    if({m_r_resp[0],m_r_last[0]}!==3'b000) $fatal(1,"last word of bank 0");
    do @(posedge clk); while(!m_r_valid[0]);
    if({m_r_resp[0],m_r_last[0]}!==3'b111) $fatal(1,"cross-bank response");
    $display("0x100007fc + 2 beats: OKAY then DECERR (split required)");
    @(negedge clk); m_r_ready[0]=0;
`endif
    noisy=1;
    fork
      repeat(32) begin wr(0,'h10000000,8); rd(0,'h10000000,8); end
      repeat(32) begin wr(1,'h10000100,8); rd(1,'h10000100,8); end
    join
`ifndef PRODUCTION
    fork
      repeat(32) begin wr(0,'h40007034,1); rd(0,'h40007034,1); end
      repeat(32) begin wr(1,'h40007038,1); rd(1,'h40007038,1); end
    join
`endif
`else
    start=cycle; repeat(32) rd(0,'h10000000,1); $write("32 reads=%0d ",cycle-start);
    start=cycle; repeat(32) wr(0,'h10000000,1); $display("32 writes=%0d",cycle-start);
    if(M==2) begin
      start=cycle;
      fork repeat(32) rd(0,'h10000000,1); repeat(32) rd(1,SECOND,1); join
      $write("64 reads split=%0d ",cycle-start);
      checkRR=1; start=cycle;
      fork repeat(32) rd(0,'h10000000,1); repeat(32) rd(1,'h10000100,1); join
      $display("same=%0d",cycle-start);
      fork repeat(32) wr(0,'h10000000,1); repeat(32) wr(1,'h10000100,1); join
      checkRR=0;
      if(grants!=64 || writeGrants!=64) $fatal(1,"missing grants");
      stallFlash=1;
      fork
        rd(0,'h20000000,16);
        begin
          wait(targets[1].reading); @(negedge clk); start=cycle;
          repeat(8) begin rd(1,'h40000100,1); wr(1,SECOND,1); end
          $display("8 MMIO->SRAM copies while Flash stalled=%0d",cycle-start);
          stallFlash=0;
        end
      join
      noisy=1;
      fork stress(0,0); stress(1,0); stress(0,1); stress(1,1); join
`ifdef PRODUCTION
      $display("PASS 4096 read/write bursts, randomized stalls, bounded arbitration and stable responses");
`endif
    end
`endif
    $display("PASS"); $finish;
  end
endmodule
