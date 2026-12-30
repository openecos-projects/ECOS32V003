`timescale 1ns/1ps
module loader_tb;
  bit clock,reset,boot0=1,rx=1;
  wire [108:0] io_in,io_out,io_oe;
  MacroTop dut(.*);
  always #(500.0/`MHZ) clock=!clock;
  wire tx=io_oe[0]?io_out[0]:1'b1;
  wire cs=io_out[3] || !io_oe[3], sck=io_out[2], mosi=io_out[4];
  bit [7:0] memory[0:32767], scratch[0:255];
  bit [31:0] shift;
  bit [7:0] opcode;
  bit [23:0] address;
  bit wel, badid, corrupt, blocked;
  integer n,seen,polls,programs,erases,reads,overlap,bankA,bankB;
  integer density,probes;
  bit malformed,interrupted,restarted,commitFault;
  wire [23:0] jedec=badid ? 24'h123456 : {16'hef40,density[7:0]};
  function automatic [31:0] sfdp_word(input [23:0] a);
    case(a)
      0:sfdp_word=32'h50444653;
      4:sfdp_word=32'hff000106;
      8:sfdp_word=32'h10010600;
      12:sfdp_word=32'hff000080;
      'h80:sfdp_word=32'hfff120e5;
      'h84:sfdp_word=malformed ? 32'hffffffff : (1<<(density+3))-1;
      'ha8:sfdp_word=32'h80;
      default:sfdp_word=0;
    endcase
  endfunction
  wire [31:0] parameterWord=sfdp_word(address);
  wire [7:0] sr={2'b0,blocked,3'b0,wel,polls!=0};
  wire [7:0] current=memory[(int'(address)+(seen-(opcode==3?32:40))/8)&32767];
  wire miso=(opcode==8'h5a && seen>=40 && seen<72) ? parameterWord[((seen-40)/8)*8+7-seen%8] :
            (opcode==5 && seen>=8 && seen<16) ? sr[15-seen] :
            (opcode==8'h9f && seen>=8 && seen<32) ? jedec[31-seen] :
            ((opcode==3 && seen>=32) || (opcode==11 && seen>=40)) ? current[7-seen%8] : 0;
  assign io_in={78'b0,boot0,1'b1,23'b0,miso,3'b0,rx,1'b0};
  always @(posedge sck or posedge cs) begin
    if(cs) begin
      if(n>0) case(opcode)
        6:begin if(polls!=0 || blocked || badid || malformed || probes<7) $fatal(1,"unsafe WREN"); wel=1; end
        8'h20:begin
          if(!wel || n!=32 || int'(address)!=4096*erases || erases>=8) $fatal(1,"erase address %h",address);
          for(integer j=0;j<4096;j++) memory[int'(address)+j]='1;
          erases++; wel=0; polls=3;
        end
        2:begin
          if(!wel || n<=32 || n>2080 || n%8!=0) $fatal(1,"page %h n=%d",address,n);
          if(address==0) begin
            if(n!=64 || reads!=(length+3)/4 || corrupt) $fatal(1,"premature entry write");
          end else if(int'(address)!=(programs==0?4:256*programs) || int'(address[7:0])+(n-32)/8>256) $fatal(1,"page offset");
          for(integer j=0;j<(n-32)/8;j++) memory[int'(address)+j]&=scratch[j];
          if(corrupt && programs==0) memory[4]^=1;
          if(commitFault && address==0) memory[0]^=1;
          programs++; wel=0; polls=2;
        end
        5:if(polls!=0) polls--;
        3:begin
          if(int'(address)!=(reads==(length+3)/4?0:4*reads)) $fatal(1,"read offset");
          if(reads==0 && {memory[0],memory[1],memory[2],memory[3]}!==32'hffffffff) $fatal(1,"entry not erased");
          reads++;
        end
        8'h5a:begin if(n!=72 || polls!=0) $fatal(1,"SFDP frame");probes++;end
        8'h9f,8'h35,8'h66,8'h99:if(polls!=0) $fatal(1,"busy access");
        8'hab,8'hff,8'h0b: ;
        default:$fatal(1,"bad opcode %h",opcode);
      endcase
      n=0;opcode=0;shift=0;address=0;
    end else begin
      shift={shift[30:0],mosi}; n++;
      if(n==8) opcode=shift[7:0];
      if(n==32) address=shift[23:0];
      if(n>32 && opcode==2 && n%8==0) scratch[(n-32)/8-1]=shift[7:0];
    end
  end
  always @(negedge sck or posedge cs) if(cs) seen=0; else seen=n;
  always @(posedge clock) if(dut.soc.dma_mem_aw_valid && dut.soc.fabric_m_1_aw_ready) begin
    case(dut.soc.dma_mem_aw_payload_addr[31:9])
      23'h080010:bankA++;
      23'h080011:bankB++;
      default:$fatal(1,"DMA outside buffers %h",dut.soc.dma_mem_aw_payload_addr);
    endcase
    if(!cs && opcode==2) overlap++;
  end
  realtime period_ns;
  task automatic send(input [7:0] v);
    rx=0; #(period_ns);
    for(integer i=0;i<8;i++) begin rx=v[i]; #(period_ns); end
    rx=1; #(period_ns);
  endtask
  task automatic expect_byte(input [7:0] v);
    reg [7:0] got;
    @(negedge tx); #(period_ns*1.5);
    for(integer i=0;i<8;i++) begin got[i]=tx; #(period_ns); end
    if(got!==v || !tx) $fatal(1,"UART got %h expected %h pages=%d reads=%d",got,v,programs,reads);
  endtask
  reg [7:0] rompacket[0:`LOADER_SIZE+11],manifest[0:15],packets[0:33791];
  integer length,rate;
  bit retryPage,brokenHeader,tooLarge;
  task automatic page_send(input integer idx,input bit damage);
    for(integer i=0;i<264;i++) send(packets[264*idx+i]^((damage && i==4)?8'h01:8'h00));
  endtask
  initial begin
    if(!$value$plusargs("density=%d",density)) density=24;
    tooLarge=$test$plusargs("tooLarge");
    malformed=$test$plusargs("malformed");commitFault=$test$plusargs("commitFault");
    interrupted=$test$plusargs("interrupt");
    polls=4;
    period_ns=1.0e9/115200;
    if(!$value$plusargs("size=%d",length) || !$value$plusargs("rate=%d",rate)) $fatal;
    badid=$test$plusargs("badid"); blocked=$test$plusargs("blocked");
    corrupt=$test$plusargs("corrupt"); retryPage=$test$plusargs("retry"); brokenHeader=$test$plusargs("badheader");
    $readmemh("loader.hex",rompacket);
    if(tooLarge) $readmemh("oversize.hex",manifest);else $readmemh("manifest.hex",manifest);
    $readmemh("pages.hex",packets);
    do begin
    period_ns=1.0e9/115200;
    #1 reset=1; repeat(8) @(negedge clock); reset=0;
    expect_byte(8'h52);
    fork
      begin for(integer i=0;i<12;i++) send(rompacket[i]); end
      expect_byte(8'h47);
    join
    fork
      begin for(integer i=12;i<`LOADER_SIZE+12;i++) send(rompacket[i]); end
      expect_byte(6);
    join
    expect_byte(8'h46); expect_byte(`MHZ==100?10:5);
    fork send(rate[7:0]); expect_byte(8'h53); join
    #30000; period_ns=1000.0/rate;
    send(8'h55);
    if(badid || blocked || malformed) begin
      expect_byte(8'he2); if(erases!=0 || programs!=0) $fatal; $display("PASS reject device");
    end else begin
      expect_byte(8'h48);
      for(integer i=0;i<16;i++) send(manifest[i]^((i==1 && brokenHeader)?8'h01:8'h00));
      if(brokenHeader || tooLarge) begin
        expect_byte(8'he1); if(erases!=0 || programs!=0 || wel) $fatal;
        $display("PASS reject header, oversize=%0d",tooLarge);
      end
      else begin
        for(integer j=0;j<(length+255)/256;j++) begin
          expect_byte(8'h47);
          if(j==0 && retryPage) begin
            page_send(j,1); expect_byte(8'h52); if(erases!=0 || programs!=0) $fatal;
          end
          page_send(j,0);
          if(interrupted && !restarted) begin
            wait(programs==1);@(negedge clock);
            if(polls==0 || memory[0]!=255) $fatal(1,"unsafe restart");
            reset=1;restarted=1;interrupted=0;programs=0;erases=0;probes=0;
            $display("PASS reset during WIP before entry commit");
            break;
          end
        end
        if(reset) continue;
        for(integer s=0;s<(length+4095)/4096;s++) expect_byte(8'h56);
        expect_byte((corrupt||commitFault)?8'he5:8'h06);
        if(corrupt||commitFault) $display("PASS reject readback CRC or entry");
        else begin
          if(programs!=(length+255)/256+(length>4?1:0) || erases!=(length+4095)/4096 || reads!=(length+3)/4+1) $fatal(1,"counts");
          if(length>256 && (bankB==0 || overlap==0)) $fatal(1,"missing overlap");
          for(integer k=0;k<length;k++) if(memory[k]!==packets[(k/256)*264+4+(k%256)]) $fatal(1,"byte %d",k);
          for(integer k=length;k<erases*4096;k++) if(memory[k]!==255) $fatal(1,"tail %d",k);
          $display("verified %0d bytes, programs=%0d sectors=%0d DMA A/B=%0d/%0d concurrent bytes=%0d JEDEC=%h",length,programs,erases,bankA,bankB,overlap,jedec);
          if(length==4) begin $display("PASS four-byte commit only");$finish;end
          @(negedge clock); boot0=0; reset=1; repeat(10) @(negedge clock);reset=0;
          wait(io_oe[1:0]===3 && io_out[1:0]===2);
          $display("PASS %0d MHz / %0d Mbaud DMA Flash -> XIP",`MHZ,rate);
        end
      end
    end
    end while(reset);
    $finish;
  end
  initial begin #1000000000; $fatal(1,"timeout programs=%d reads=%d",programs,reads); end
endmodule
