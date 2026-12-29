// ID-less CPU-only target. Native Darch interrupt controllers use ID zero.
module darch_irq_flat #(parameter integer SYS_CLOCK_MHZ = 100) (
  input wire clock, reset, input wire [31:0] sources,
  output wire eip, sip, tip,
  input wire axi_aw_valid, output wire axi_aw_ready,
  input wire [31:0] axi_aw_payload_addr, input wire [7:0] axi_aw_payload_len,
  input wire [2:0] axi_aw_payload_size, input wire [1:0] axi_aw_payload_burst,
  input wire axi_w_valid, output wire axi_w_ready,
  input wire [31:0] axi_w_payload_data, input wire [3:0] axi_w_payload_strb,
  input wire axi_w_payload_last, output wire axi_b_valid, input wire axi_b_ready,
  output wire [1:0] axi_b_payload_resp,
  input wire axi_ar_valid, output wire axi_ar_ready,
  input wire [31:0] axi_ar_payload_addr, input wire [7:0] axi_ar_payload_len,
  input wire [2:0] axi_ar_payload_size, input wire [1:0] axi_ar_payload_burst,
  output wire axi_r_valid, input wire axi_r_ready,
  output wire [31:0] axi_r_payload_data, output wire [1:0] axi_r_payload_resp,
  output wire axi_r_payload_last
);
  axi_if p();
  axi_if c();
  darch_plic plic(.clock(clock), .reset(reset), .irq_src(sources), .irq_cpu(eip), .axi_s(p));
  darch_clint #(.SYS_CLOCK_MHZ(SYS_CLOCK_MHZ)) clint(.sys_clk(clock), .rst_n(!reset),
    .clint_sip(sip), .clint_tip(tip), .axi_s(c));

  localparam [31:0] TIMEBASE=32'he0001000, MSIP=32'he0001010, PRIORITY=32'he1000000,
    PENDING=32'he1001000, ENABLE=32'he1002000, THRESHOLD=32'he1200000, CLAIM=32'he1200004;
  localparam [1:0] OK=0, SLVERR=2, DECERR=3;
  function automatic [1:0] access_resp(input [31:0] addr, input [7:0] len,
      input [2:0] size, input [1:0] burst, input wr);
    begin
      if (!(addr >= TIMEBASE && addr <= MSIP || addr >= PRIORITY && addr < PRIORITY+128 ||
            addr == PENDING || addr == ENABLE || addr == THRESHOLD || addr == CLAIM))
        access_resp = DECERR;
      else if (addr[1:0] != 0 || len != 0 || size != 2 || burst[1] ||
               (wr && (addr==PENDING || addr==PRIORITY || addr==TIMEBASE || addr==TIMEBASE+4)))
        access_resp = SLVERR;
      else access_resp = OK;
    end
  endfunction

  // Validate before issuing a potentially destructive claim. For rejected
  // bursts return exactly ARLEN+1 error beats, even under backpressure.
  reg [31:0] ra, wa, data;
  reg [7:0] remaining;
  reg [1:0] read_resp, write_resp;
  reg read_addr, read_data, have_addr, send_aw, send_w, write_ack;
  wire rp = ra[24], wp = wa[24];
  assign axi_ar_ready = !reset && !read_addr && !read_data;
  assign axi_r_valid = read_data && (read_resp!=OK || (rp ? p.rvalid : c.rvalid));
  assign axi_r_payload_resp = read_resp;
  assign axi_r_payload_data = read_resp!=OK ? 0 : (rp ? p.rdata : c.rdata);
  assign axi_r_payload_last = remaining==0;
  always @(posedge clock) begin
    if (reset) begin
      read_addr <= 0; read_data <= 0; ra <= 0; remaining <= 0; read_resp <= OK;
    end else begin
      if (axi_ar_ready && axi_ar_valid) begin
        ra <= axi_ar_payload_addr;
        remaining <= axi_ar_payload_len;
        read_resp <= access_resp(axi_ar_payload_addr,axi_ar_payload_len,axi_ar_payload_size,axi_ar_payload_burst,0);
        read_addr <= 1;
      end
      if (read_addr && (read_resp!=OK || (rp ? p.arready : c.arready))) begin
        read_addr <= 0; read_data <= 1;
      end
      if (axi_r_valid && axi_r_ready) begin
        if (remaining==0) read_data <= 0;
        else remaining <= remaining-1'b1;
      end
    end
  end

  // Backpressure W until AW is captured. Never forward a partial write or
  // truncate an out-of-range complete ID into a different in-service source.
  assign axi_aw_ready = !reset && !have_addr && !write_ack;
  assign axi_w_ready = have_addr;
  assign axi_b_valid = write_ack && (write_resp!=OK || (wp ? p.bvalid : c.bvalid));
  assign axi_b_payload_resp = write_resp;
  always @(posedge clock) begin
    if (reset) begin
      have_addr <= 0; send_aw <= 0; send_w <= 0; write_ack <= 0;
      wa <= 0; data <= 0; write_resp <= OK;
    end else begin
      if (axi_aw_valid && axi_aw_ready) begin
        wa <= axi_aw_payload_addr; have_addr <= 1;
        write_resp <= access_resp(axi_aw_payload_addr,axi_aw_payload_len,axi_aw_payload_size,axi_aw_payload_burst,1);
      end
      if (axi_w_ready && axi_w_valid) begin
        if (write_resp==OK && (!axi_w_payload_last || axi_w_payload_strb!=15 ||
            (wa==CLAIM && |axi_w_payload_data[31:5]))) write_resp <= SLVERR;
        if (axi_w_payload_last) begin
          have_addr <= 0; write_ack <= 1; data <= axi_w_payload_data;
          if (write_resp==OK && axi_w_payload_strb==15 && !(wa==CLAIM && |axi_w_payload_data[31:5])) begin
            send_aw <= 1; send_w <= 1;
          end
        end
      end
      if (send_aw && (wp ? p.awready : c.awready)) send_aw <= 0;
      if (send_w && (wp ? p.wready : c.wready)) send_w <= 0;
      if (axi_b_valid && axi_b_ready) write_ack <= 0;
    end
  end

  // Both slaves implement single-beat OKAY responses only.
`define IRQ_BUS(bus,rsel,wsel) \
  assign bus.arid=0; assign bus.araddr=ra; assign bus.arlen=0; assign bus.arsize=2; assign bus.arburst=0; \
  assign bus.arvalid=read_addr && read_resp==OK && (rsel); \
  assign bus.rready=read_data && read_resp==OK && (rsel) && axi_r_ready; \
  assign bus.awid=0; assign bus.awaddr=wa; assign bus.awlen=0; assign bus.awsize=2; assign bus.awburst=0; \
  assign bus.awvalid=send_aw && (wsel); \
  assign bus.wdata=data; assign bus.wstrb=15; assign bus.wlast=1; assign bus.wvalid=send_w && (wsel); \
  assign bus.bready=write_ack && write_resp==OK && (wsel) && axi_b_ready;
  `IRQ_BUS(p,rp,wp)
  `IRQ_BUS(c,!rp,!wp)
`undef IRQ_BUS
endmodule
