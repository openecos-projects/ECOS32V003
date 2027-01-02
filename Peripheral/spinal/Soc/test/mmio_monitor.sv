`timescale 1ns/1ps
// Assert the ready/valid contract on the fabric side of the optional slice.
// Ignore aborted handshakes only across a real system reset.
module mmio_channel #(parameter WIDTH=1, parameter NAME="?")(
  input clk, resetn, valid, ready, input [WIDTH-1:0] payload
);
  reg blocked;
  reg [WIDTH-1:0] held;
  always @(posedge clk or negedge resetn) begin
    if(!resetn) blocked <= 0;
    else begin
      if(blocked && (valid!==1 || held!==payload))
        $fatal(1,"AXI %s withdrawn or changed under backpressure",NAME);
      blocked <= valid && !ready;
      if(valid && !ready) held <= payload;
    end
  end
endmodule

module mmio_monitor(input clk, resetn,
  input ar, arr, arid, input [7:0] arlen, input [31:0] araddr, input [2:0] arsize, input [1:0] arburst,
  input aw, awr, awid, input [7:0] awlen, input [31:0] awaddr, input [2:0] awsize, input [1:0] awburst,
  input w, wr, wlast, input [31:0] wdata, input [3:0] strb,
  input r, rr, rid, last, input [1:0] resp, input [31:0] rdata,
  input b, br, bid, input [1:0] bresp, input busy);
  mmio_channel #(46,"AR") ca(clk,resetn,ar,arr,{arid,arlen,araddr,arsize,arburst});
  mmio_channel #(46,"AW") cw(clk,resetn,aw,awr,{awid,awlen,awaddr,awsize,awburst});
  mmio_channel #(37,"W") cd(clk,resetn,w,wr,{wlast,wdata,strb});
  mmio_channel #(36,"R") cr(clk,resetn,r,rr,{rid,last,resp,rdata});
  mmio_channel #(3,"B") cb(clk,resetn,b,br,{bid,bresp});

  // SystemFabric permits one request per direction and ID. Count read beats
  // independently of the guard, including error beats and stalled RLAST.
  reg [1:0] reads, writes, dataDone;
  reg [7:0] remaining[0:1];
  bit readOverlap, writeOverlap;
  always @(posedge clk or negedge resetn) begin
    if(!resetn) begin reads<=0; writes<=0; end
    else begin
      if(&reads) readOverlap<=1;
      if(&writes) writeOverlap<=1;
      if(busy !== (|{reads,writes})) $fatal(1,"MMIO guard occupancy mismatch");
      if(r) begin
        if(!reads[rid] || last !== (remaining[rid]==0)) $fatal(1,"unexpected R or RLAST for ID %b",rid);
        if(rr) begin
          if(last) reads[rid]<=0;
          else remaining[rid]<=remaining[rid]-1;
        end
      end
      if(b) begin
        if(!writes[bid] || !dataDone[bid]) $fatal(1,"unexpected B for ID %b",bid);
        if(br) writes[bid]<=0;
      end
      if(ar && arr) begin
        if(reads[arid] && !(r && rr && last && rid==arid)) $fatal(1,"second outstanding AR");
        reads[arid]<=1;
        remaining[arid]<=arlen;
      end
      if(aw && awr) begin
        if(writes[awid] && !(b && br && bid==awid)) $fatal(1,"second outstanding AW");
        writes[awid]<=1;
      end
    end
  end

  // Match AW and W in issue order, even when W is presented first. At most
  // two writes are outstanding. Each response must follow its own last beat.
  bit order[0:1];
  bit [7:0] length[0:1], beats[0:1];
  bit [1:0] sent, received;
  bit head, tail, dataTail;
  always @(posedge clk or negedge resetn) begin
    if(!resetn) begin
      sent=0; received=0; head=0; tail=0; dataTail=0;
      beats[0]=0; beats[1]=0; dataDone<=0;
    end else begin
      if(b && br) dataDone[bid]<=0;
      if(aw && awr) begin
        if(sent==2) $fatal(1,"too many AW commands");
        order[tail]=awid; length[tail]=awlen; tail=!tail; sent++;
      end
      if(w && wr) begin
        if(received==2) $fatal(1,"too many W bursts");
        if(wlast) begin dataTail=!dataTail; received++; end
        else begin
          if(beats[dataTail]==255) $fatal(1,"W burst exceeds 256 beats");
          beats[dataTail]++;
        end
      end
      if(sent && received) begin
        if(beats[head]!=length[head]) $fatal(1,"WLAST mismatch: AWLEN=%d, W beats=%d",length[head],beats[head]+1);
        dataDone[order[head]]<=1;
        beats[head]=0; head=!head; sent--; received--;
      end
    end
  end
endmodule
