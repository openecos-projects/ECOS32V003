`timescale 1ns/1ps
// Edge-level stimulus, not a NOR memory model. No storage, timing or WEL enforcement.
// n counts rising SCK edges. Supply the corresponding sample before the falling edge.
module tb;
 bit clk, resetn, aw,w,ar;
 bit [31:0] addr,wd;
 bit [3:0] mask;
 wire awr,wr,bv,arr,rv,cs,sck;
 wire [1:0] resp;
 wire [3:0] o,oe;
 wire [31:0] rd;
 integer mode,cycles,n,frames,quads,pp,polls,reads,high_at,last_b;
 reg [31:0] bits,qdata;
 reg [7:0] op;
 wire [7:0] sr=op==8'h35 ? (mode==4 ? 0:2) : op==5 ? ((mode==3 && polls<2) || mode==14 ? 1:0) : 0;
 wire [3:0] di=oe==0 && op==8'heb ? ((n>=21 && n<=28) ? (32'h44332211 >> (4*(28-n))) : 4'ha) : (n>8 && n<=16 ? {2'b00,sr[16-n],1'b0} : 0);
 AxiFlash dut(.clk(clk),.resetn(resetn),.dio_csn_o(cs),.dio_sck_o(sck),.dio_dio_i(di),.dio_dio_o(o),.dio_dio_oen(oe),.dio_csn_i(1'b0),.dio_sck_i(1'b0),
 .axi_aw_valid(aw),.axi_aw_ready(awr),.axi_aw_payload_addr(addr),.axi_aw_payload_id(1'b0),.axi_aw_payload_len(8'd0),.axi_aw_payload_size(3'd2),.axi_aw_payload_burst(2'd1),
 .axi_w_valid(w),.axi_w_ready(wr),.axi_w_payload_last(1'b1),.axi_w_payload_strb(mask),.axi_w_payload_data(wd),.axi_b_ready(1'b1),.axi_b_valid(bv),.axi_b_payload_resp(resp),
 .axi_ar_valid(ar),.axi_ar_ready(arr),.axi_ar_payload_addr(32'h20000120),.axi_ar_payload_id(1'b0),.axi_ar_payload_len(8'd0),.axi_ar_payload_size(3'd2),.axi_ar_payload_burst(2'd1),.axi_r_ready(1'b1),.axi_r_valid(rv),.axi_r_payload_data(rd));
 always #(`HALF) clk=!clk;
 always @(negedge cs) begin n=0;bits=0;op=0;quads=0;qdata=0;frames++; if(frames<13) $write("CS low @%0d highgap=%0d ",cycles,cycles-high_at); end
 always @(posedge sck) if(!cs) begin
   if(oe==15) begin quads++; qdata={qdata[27:0],o}; end
   else if(oe==1) bits={bits[30:0],o[0]};
   n++; if(n==8) begin op=bits[7:0]; if(op==8'h32) pp++; end
 end
 always @(posedge cs) if(resetn) begin high_at=cycles; if(op==5) polls++; if(frames<13) $display("op=%h bits=%h clocks=%0d quad=%0d qdata=%h end=%0d",op,bits,n,quads,qdata,cycles); end
 always @(posedge clk) begin cycles++; if(bv) begin $display("B @%0d resp=%b CS=%b n=%d",cycles,resp,cs,n); last_b=cycles;end if(rv) begin reads++;$display("R @%0d rd=%h",cycles,rd); end end
 task automatic write(input [31:0] a,d,input [3:0] s);
  begin @(negedge clk);addr=a;wd=d;mask=s;aw=1;w=1;
  fork begin do @(posedge clk);while(!awr); @(negedge clk);aw=0;end begin do @(posedge clk);while(!wr); @(negedge clk);w=0;end join
  wait(bv); @(negedge clk);end
 endtask
 task automatic read;
  begin @(negedge clk);ar=1;do @(posedge clk);while(!arr);@(negedge clk);ar=0;wait(rv);@(negedge clk);end
 endtask
 initial begin
  cycles=0;frames=0;pp=0;polls=0;reads=0;high_at=0;last_b=0;
  if(!$value$plusargs("mode=%d",mode))mode=0;
  resetn=1; #1 resetn=0; repeat(4) @(negedge clk);resetn=1;
  repeat(3200) @(posedge clk);
  case(mode)
    0:write('h20000120,'h11223344,15);
    1:begin write('h20000120,'h11223344,15);write('h20000124,'h55667788,15);end
    2:begin read();write('h20000120,'h11223344,1);read();end
    3:write('h21000004,'h123000,15);
    4:read();
    5:begin write('h20000120,'h11223344,0); repeat(64) @(posedge clk); read();end
    6:begin read();write('h21000004,'h123000,15);repeat(200) @(posedge clk); read();end
    7:begin write('h20000120,'h11223344,15);repeat(80) @(posedge clk); read();end
    8:begin write('h200001fc,'h11223344,15);write('h20000200,'h55667788,15);read();end
    9:begin write('h20000120,'h11223344,15);write('h20000124,'h55667788,15);write('h20000128,'hdeadbeef,15);read();end
    10:begin write('h20000120,'h11223344,15);write('h20000130,'h55667788,15);read();end
    11:begin write('h21000004,'h123000,15);write('h21000004,'h234000,15);write('h21000004,'h345000,15);end
    12:begin read();repeat(10) @(posedge clk);read();end
    14:begin write('h21000004,'h123000,15); repeat(80) @(posedge clk); read();end
    15:begin write('h20000120,'h11223344,1);repeat(24) @(posedge clk);read();end
    13:begin write('h20000120,'h11223344,15);write('h20000124,'h55667788,15);repeat(20) @(posedge clk);write('h20000128,'hdeadbeef,15);read();end
  endcase
 end
 initial begin repeat(3900) @(negedge clk); $display("SUMMARY mode=%0d B=%0d R=%0d frames=%0d PP=%0d polls=%0d cs=%b n=%0d quad=%0d qdata=%h fsm=%0d cnt=%0d",mode,last_b,reads,frames,pp,polls,cs,n,quads,qdata,dut.core_driver_fsm_stateReg,dut.core_driver_fsm_cnt); $finish; end
endmodule
