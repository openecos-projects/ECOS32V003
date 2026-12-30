`timescale 1ns/1ps
module xip_tb;
  bit clk,resetn,ar,rr;
  bit [31:0] addr;
  bit [7:0] len;
  bit [1:0] burst=1;
  bit [2:0] size=2;
  wire cs,sck,arr,rv,last,id;
  wire [1:0] resp;
  wire [31:0] rd;
  wire [3:0] dq,oe;
  integer cycles=0, edges, frames=0, reads=0,quadN,dummyN;
  reg [7:0] cmd;
  reg [31:0] header;
  bit crm;
  reg [3:0] di;
  always #(500.0/`MHZ) clk=!clk;
  always @(posedge clk) cycles++;
  function automatic [7:0] octet(input [23:0] a);
    octet=a[7:0]^a[15:8]^a[23:16]^8'ha5;
  endfunction
  function automatic [31:0] word_at(input [23:0] a);
    word_at={octet(a+3),octet(a+2),octet(a+1),octet(a)};
  endfunction
`ifdef RT_PS
  `include "mpw_peer.svh"
`else
  localparam integer word_cycles=8;
  AxiFlash dut(.clk(clk),
`ifdef FLASH_STANDALONE
    .resetn(resetn),
`else
    .systemResetn(resetn),
`endif
    .isp(1'b0),.dio_sck_i(1'b0),.dio_csn_i(1'b1),
    .dio_dio_i(di),.dio_dio_o(dq),.dio_dio_oen(oe),.dio_csn_o(cs),.dio_sck_o(sck),
    .axi_ar_valid(ar),.axi_ar_ready(arr),.axi_ar_payload_addr(addr),.axi_ar_payload_id(1'b1),
    .axi_ar_payload_size(size),.axi_ar_payload_len(len),.axi_ar_payload_burst(burst),
    .axi_r_ready(rr),.axi_r_valid(rv),.axi_r_payload_resp(resp),.axi_r_payload_data(rd),
    .axi_r_payload_id(id),.axi_r_payload_last(last),
    .axi_aw_valid(1'b0),.axi_w_valid(1'b0),.axi_b_ready(1'b1),
    .ctrl_aw_valid(1'b0),.ctrl_w_valid(1'b0),.ctrl_ar_valid(1'b0),.ctrl_b_ready(1'b1),.ctrl_r_ready(1'b1));
  always @(negedge cs) if(resetn) begin
    frames++; edges=0; quadN=0; dummyN=0; cmd=0; header=0;
  end
  always @(posedge sck) if(!cs) begin
    edges++; di=0;
    if(frames==1) begin
      if({oe,dq}!==8'hff) $fatal(1,"CRM exit");
    end else if(!crm && edges<=8) begin
      if(oe!==1) $fatal(1,"opcode direction");
      cmd={cmd[6:0],dq[0]};
      if(edges==8) case(frames)
        2:if(cmd!==8'hab) $fatal(1,"wake");
        3:if(cmd!==8'h05) $fatal(1,"busy probe");
        4:if(cmd!==8'h66) $fatal(1,"reset enable");
        5:if(cmd!==8'h99) $fatal(1,"reset");
        6:if(cmd!==8'h35) $fatal(1,"status");
        default:if(cmd!==8'heb) $fatal(1,"unexpected opcode %h",cmd);
      endcase
    end else if(frames==3 || frames==6) begin
      if(frames==6 && edges==15) di[1]=1;
    end else if(quadN<8) begin
      if(oe!==15) $fatal(1,"quad direction");
      header={header[27:0],dq}; quadN++;
      if(quadN==8) begin
        if(header[7:0]!==8'ha0) $fatal(1,"mode byte");
        reads++; crm=1;
      end
    end else begin
      if(oe!==0) $fatal(1,"read bus not released");
      dummyN++;
      if(dummyN>4) di=octet(header[31:8]+(dummyN-5)/2) >> (dummyN[0]?4:0);
    end
  end
`endif
  task automatic fetch(input [23:0] offset,input integer beats,stalls);
    integer start,prev,first;
    @(negedge clk);addr=32'h20000000+offset; len=beats-1; ar=1;
    do @(posedge clk); while(!arr);
    @(negedge clk); start=cycles; ar=0;
    for(integer i=0;i<beats;i++) begin
      rr=0; while(!rv) @(negedge clk);
      if(i==0) first=cycles-start;
      if(i!=0 && !stalls && cycles-prev!=word_cycles) $fatal(1,"sequential interval=%d",cycles-prev);
      prev=cycles;
      repeat(stalls) begin
        // The peer drives the final nibble at negedge clk. Check on AXI's sampling edge.
        @(posedge clk);
        if({rv,resp,id,last,rd}!=={1'b1,2'b00,1'b1,i==beats-1,word_at(offset+4*i)}) $fatal(1,"stalled R beat=%d got=%h expected=%h",i,rd,word_at(offset+4*i));
        @(negedge clk);
      end
      rr=1; @(posedge clk);
      if({rv,resp,id,last,rd}!=={1'b1,2'b00,1'b1,i==beats-1,word_at(offset+4*i)}) $fatal(1,"AXI %h got=%h expected=%h",offset+4*i,rd,word_at(offset+4*i));
      @(negedge clk); rr=0;
    end
    $display("XIP offset=%h beats=%0d stalls=%0d first=%0d total=%0d",offset,beats,stalls,first+1,cycles-start);
  endtask
  task automatic exercise(input integer offset,beats,width,kind,input bit invalid=0);
    integer cursor,wrapMask;
    cursor=offset;wrapMask=(beats<<width)-1;
    size=width;burst=kind;addr=32'h20000000+offset;len=beats-1;ar=1;
    do @(posedge clk);while(arr!==1);@(negedge clk);ar=0;
    for(integer b=0;b<beats;b++) begin
      while(rv!==1) @(negedge clk);
      repeat(1+$urandom_range(6)) begin
        @(posedge clk);
        if({rv,resp,id,last,rd}!=={1'b1,invalid,1'b0,1'b1,b==beats-1,invalid?32'd0:word_at(cursor&'hfffffc)})
          $fatal(1,"burst=%d size=%d beat=%d addr=%h data=%h resp=%b",kind,width,b,cursor,rd,resp);
        @(negedge clk);
      end
      rr=1;@(negedge clk);rr=0;
      if(kind==1) cursor+=1<<width;
      if(kind==2) cursor=(offset&~wrapMask)|((cursor+(1<<width))&wrapMask);
    end
  endtask
`ifdef RT_PS
  `include "mpw_cases.svh"
`else
  initial begin
    resetn=1; #1 resetn=0; repeat(5) @(negedge clk); resetn=1;
    repeat(3800) @(negedge clk);
    fetch('h0000f0,16,0); fetch('h00012c,1,0); fetch('h120000,1,0);
    fetch('h00a100,16,13); fetch('hfffffc,1,0); fetch(0,1,0);
    if(reads!=5) $fatal(1,"unexpected read frames %0d",reads);
    for(integer width=0;width<=2;width++) begin
      exercise('h2400,16,width,0);
      exercise('h3000,256,width,1);
      for(integer beats=2;beats<=16;beats*=2) exercise('h4000+((beats-1)<<width),beats,width,2);
    end
    exercise(0,4,2,3,1);exercise(0,4,3,1,1);exercise('h1000000,1,2,1,1);
    exercise('hffffc0,16,2,1);
    $display("PASS XIP FIXED, INCR x256, WRAP 2/4/8/16, narrow reads, errors and stalls");
    $display("PASS quad XIP %0d MHz",`MHZ); $finish;
  end
  initial #1500000 $fatal(1,"timeout");
`endif
endmodule
