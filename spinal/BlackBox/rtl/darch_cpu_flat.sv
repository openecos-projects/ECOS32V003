// Preserve the native ECOS32V003 interface and CPU parameters. Only flatten the AXI pins.
module darch_cpu_flat (
    input wire clock, reset, clint_sip, clint_tip, plic_eip,
    output wire [3:0]  axi_arid,
    output wire [31:0] axi_araddr,
    output wire [7:0]  axi_arlen,
    output wire [2:0]  axi_arsize,
    output wire [1:0]  axi_arburst,
    output wire        axi_arvalid,
    input  wire        axi_arready,
    input  wire [3:0]  axi_rid,
    input  wire [31:0] axi_rdata,
    input  wire [1:0]  axi_rresp,
    input  wire        axi_rlast, axi_rvalid,
    output wire        axi_rready,
    output wire [3:0]  axi_awid,
    output wire [31:0] axi_awaddr,
    output wire [7:0]  axi_awlen,
    output wire [2:0]  axi_awsize,
    output wire [1:0]  axi_awburst,
    output wire        axi_awvalid,
    input  wire        axi_awready,
    output wire [31:0] axi_wdata,
    output wire [3:0]  axi_wstrb,
    output wire        axi_wlast, axi_wvalid,
    input  wire        axi_wready,
    input  wire [3:0]  axi_bid,
    input  wire [1:0]  axi_bresp,
    input  wire        axi_bvalid,
    output wire        axi_bready
);
    axi_if bus();
    darch_cpu core (
        .clock(clock), .reset(reset), .clint_sip(clint_sip), .clint_tip(clint_tip),
        .plic_eip(plic_eip), .axi_m(bus),
        .pmc_inst_ok(), .pmc_inst_mok(), .pmc_inst_jmp(), .pmc_inst_type()
    );

    assign axi_arid    = bus.arid;
    assign axi_araddr  = bus.araddr;
    assign axi_arlen   = bus.arlen;
    assign axi_arsize  = bus.arsize;
    assign axi_arburst = bus.arburst;
    assign axi_arvalid = bus.arvalid;
    assign bus.arready = axi_arready;
    assign bus.rid     = axi_rid;
    assign bus.rdata   = axi_rdata;
    assign bus.rresp   = axi_rresp;
    assign bus.rlast   = axi_rlast;
    assign bus.rvalid  = axi_rvalid;
    assign axi_rready  = bus.rready;

    assign axi_awid    = bus.awid;
    assign axi_awaddr  = bus.awaddr;
    assign axi_awlen   = bus.awlen;
    assign axi_awsize  = bus.awsize;
    assign axi_awburst = bus.awburst;
    assign axi_awvalid = bus.awvalid;
    assign bus.awready = axi_awready;
    assign axi_wdata   = bus.wdata;
    assign axi_wstrb   = bus.wstrb;
    assign axi_wlast   = bus.wlast;
    assign axi_wvalid  = bus.wvalid;
    assign bus.wready  = axi_wready;
    assign bus.bid     = axi_bid;
    assign bus.bresp   = axi_bresp;
    assign bus.bvalid  = axi_bvalid;
    assign axi_bready  = bus.bready;
endmodule
