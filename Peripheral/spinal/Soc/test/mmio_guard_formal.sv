// A single arbitrary 4 KiB page is sufficient for a universal check. Compare
// against a bitmap of the initiators holding that page, independent of the
// implementation's stored page numbers. No fairness or timing assumptions.
module mmio_guard_formal(input clk, resetn, reboot,
    input arv, arr, arid, awv, awr, awid, rv, rr, rid, last, bv, br, bid, wv, wr,
    input [5:0] arpage, awpage);
  (* anyconst *) reg [5:0] page;
  wire ar_ready, ar_valid, aw_ready, aw_valid, r_valid, r_ready, b_valid, b_ready;
  wire w_valid, w_ready, busy, hit;
  MmioGuardProbe dut(.clk(clk), .resetn(resetn), .reboot(reboot), .page(page), .busy(busy), .hit(hit),
    .up_ar_valid(arv), .up_ar_ready(ar_ready), .up_ar_payload_addr({14'h1000,arpage,12'd0}),
    .up_ar_payload_id(arid), .down_ar_valid(ar_valid), .down_ar_ready(arr),
    .up_aw_valid(awv), .up_aw_ready(aw_ready), .up_aw_payload_addr({14'h1000,awpage,12'd0}),
    .up_aw_payload_id(awid), .down_aw_valid(aw_valid), .down_aw_ready(awr),
    .up_w_valid(wv), .up_w_ready(w_ready), .down_w_valid(w_valid), .down_w_ready(wr),
    .up_r_valid(r_valid), .up_r_ready(rr), .down_r_valid(rv), .down_r_ready(r_ready),
    .down_r_payload_last(last), .down_r_payload_id(rid),
    .up_b_valid(b_valid), .up_b_ready(br), .down_b_valid(bv), .down_b_ready(b_ready),
    .down_b_payload_id(bid));

  wire [3:0] start = {2'b01 << awid, 2'b01 << arid} &
                     {{2{awv && awr && !reboot}}, {2{arv && arr && !reboot}}};
  wire [3:0] finish = {2'b01 << bid, 2'b01 << rid} & {{2{bv && br}}, {2{rv && rr && last}}};
  wire [3:0] selected = {{2{awpage == page}}, {2{arpage == page}}};
  reg [3:0] outstanding, holding;
  always @(posedge clk) begin
    if (!resetn) begin
      outstanding <= 0;
      holding <= 0;
    end else begin
      outstanding <= (outstanding & ~finish) | start;
      holding <= (holding & ~finish) | (start & selected);
    end
  end
  always @* begin
    if ($initstate) assume(!resetn);
    if (resetn) begin
      // The crossbar limits each ID to one outstanding command per direction.
      assume((start & outstanding & ~finish) == 0);
      assume((finish & ~outstanding) == 0);
      assert({ar_ready,ar_valid,aw_ready,aw_valid} == ({arr,arv,awr,awv} & {4{!reboot}}));
      assert({r_valid,r_ready,b_valid,b_ready,w_valid,w_ready} == {rv,rr,bv,br,wv,wr});
      assert(busy == (|outstanding));
      assert(hit == (|holding || (!reboot && ((arv && arpage == page) || (awv && awpage == page)))));
      cover(&outstanding && &holding && reboot && rv && !rr && bv && !br);
      cover(holding == 4'b1001 && rv && rr && !last && !rid && bv && br && bid);
    end
  end
endmodule
