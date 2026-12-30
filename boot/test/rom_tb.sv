`timescale 1ns/1ps
// Exercise the actual vendor synchronous ROM view and the SoC's CPU-only bus adapter.
module rom_tb;
  bit clk,resetn,ar,rr,aw,w,br,last;
  bit [31:0] addr;
  bit [7:0] len;
  wire arr,rv,rlast,awr,wr,bv;
  wire [31:0] rd;
  wire [1:0] rresp,bresp;
  reg [31:0] expected[0:1023];
  BootRom dut(.clk(clk),.systemResetn(resetn),.axi_ar_valid(ar),.axi_ar_ready(arr),
    .axi_ar_payload_addr(addr),.axi_ar_payload_len(len),.axi_ar_payload_size(3'd2),.axi_ar_payload_burst(2'd1),
    .axi_r_ready(rr),.axi_r_valid(rv),.axi_r_payload_data(rd),.axi_r_payload_last(rlast),.axi_r_payload_resp(rresp),
    .axi_aw_valid(aw),.axi_aw_ready(awr),.axi_aw_payload_addr(addr),.axi_aw_payload_len(len),
    .axi_aw_payload_size(3'd2),.axi_aw_payload_burst(2'd1),.axi_w_valid(w),.axi_w_ready(wr),
    .axi_w_payload_data(32'hdeadbeef),.axi_w_payload_strb(4'hf),.axi_w_payload_last(last),
    .axi_b_ready(br),.axi_b_valid(bv),.axi_b_payload_resp(bresp));
  always #5 clk=!clk;
  task automatic step; @(posedge clk); #2; endtask
  initial begin
    $readmemb("verilog/ics55_ecos_rom_1024x32_m8_b1.romcode",expected);
    resetn=1; #1 resetn=0; step(); resetn=1; step();
    addr=32'h1fff0000; len=3; aw=1; ar=1; step(); aw=0; ar=0; w=1; rr=1;
    for(integer i=0;i<4;i++) begin
      last=i==3;
      if({wr,rv,rresp,rlast}!=={4'b1110,last}) $fatal(1,"burst %d",i);
      step();
    end
    w=0; rr=0; len=0;
    repeat(3) begin if({bv,bresp,awr}!==4'b1100) $fatal(1,"write response"); step(); end
    br=1; step(); br=0;
    for(integer i=0;i<1024;i++) begin
      addr=32'h1fff0000+4*i; ar=1; step(); ar=0; addr=0;
      repeat(3) begin
        if({rv,rresp,rlast,arr}!==5'b10010 || rd!==expected[i] || ^rd===1'bx) $fatal(1,"ROM %d %h",i,rd);
        step();
      end
      rr=1; step(); rr=0;
    end
`ifdef LOGIC_BOOT
    $display("PASS logic ROM 1024 words, read stalls and rejected bursts/writes");
`else
    $display("PASS vendor ROM 1024 words, read stalls and rejected bursts/writes");
`endif
    $finish;
  end
endmodule
