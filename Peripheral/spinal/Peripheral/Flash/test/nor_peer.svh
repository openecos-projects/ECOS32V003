  // One-sector functional peer for the UART-to-XIP smoke test. QE stays zero.
  wire cs=io_out[3] || !io_oe[3], sck=io_out[2], mosi=io_out[4];
  bit [7:0] memory[0:4095], page[0:255];
  bit [31:0] shift;
  bit [7:0] opcode;
  bit [11:0] location;
  bit write_enable;
  integer bits_seen, polls, programs, erases, reads;
  localparam [23:0] JEDEC=24'hef4018;
  wire [7:0] status={6'b0,write_enable,polls!=0};
  wire [7:0] current=memory[(int'(location)+((bits_seen-(opcode==3?32:40))/8))&4095];
  wire miso = (opcode==5 && bits_seen>=8 && bits_seen<16) ? status[15-bits_seen] :
              (opcode==8'h9f && bits_seen>=8 && bits_seen<32) ? JEDEC[31-bits_seen] :
              ((opcode==3 && bits_seen>=32) || (opcode==11 && bits_seen>=40)) ? current[7-(bits_seen%8)] : 0;
  assign io_in={78'b0,boot0,1'b1,23'b0,miso,3'b0,rx,1'b0};
  // Sample MOSI on rising SCK. MISO changes after falling SCK, including
  // the opcode-to-data boundary, so both divided and full-rate PHYs see it.
  integer received;
  always @(posedge sck or posedge cs) begin
    if(cs) begin
      if(received>0) begin
        case(opcode)
          6: write_enable=1;
          8'h20: begin
            if(!write_enable || shift[23:0]!=0 || received!=32) $fatal(1,"bad erase");
            for(integer j=0;j<4096;j++) memory[j]='1;
            erases++; write_enable=0; polls=2;
          end
          2: begin
            if(!write_enable || location!=0 || received!=288) $fatal(1,"bad program");
            for(integer j=0;j<32;j++) memory[j]&=page[j];
            programs++; write_enable=0; polls=2;
          end
          5: if(polls!=0) polls--;
          3: reads++;
          8'hab,8'h66,8'h99,8'hff,8'h9f,8'h35,8'h0b: ;
          default: $fatal(1,"unknown command %h",opcode);
        endcase
      end
      received=0; opcode=0; shift=0; location=0;
    end else begin
      shift={shift[30:0],mosi}; received++;
      if(received==8) opcode=shift[7:0];
      if(received==32) location=shift[11:0];
      if(received>32 && opcode==2 && (received%8)==0) page[(received-32)/8-1]=shift[7:0];
    end
  end
  always @(negedge sck or posedge cs) begin
    if(cs) bits_seen=0; else bits_seen=received;
  end
