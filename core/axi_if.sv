`ifndef DARCH_AXI_INTERFACE
`define DARCH_AXI_INTERFACE

interface axi_if;

//-----------------------------------------------------------------
// Logic Signal
//-----------------------------------------------------------------

    logic   [3:0]       awid;
    logic   [31:0]      awaddr;
    logic   [7:0]       awlen;
    logic   [2:0]       awsize;
    logic   [1:0]       awburst;
    logic               awvalid;
    logic               awready;

    logic   [31:0]      wdata;
    logic   [3:0]       wstrb;
    logic               wlast;
    logic               wvalid;
    logic               wready;

    logic   [3:0]       bid;
    logic   [1:0]       bresp;
    logic               bvalid;
    logic               bready;

    logic   [3:0]       arid;
    logic   [31:0]      araddr;
    logic   [7:0]       arlen;
    logic   [2:0]       arsize;
    logic   [1:0]       arburst;
    logic               arvalid;
    logic               arready;

    logic   [3:0]       rid;
    logic   [31:0]      rdata;
    logic   [1:0]       rresp;
    logic               rlast;
    logic               rvalid;
    logic               rready;

//-----------------------------------------------------------------
// Mode Port
//-----------------------------------------------------------------

    // axi 主设备
    modport master 
    (
        output          awid,
        output          awaddr,
        output          awlen,
        output          awsize,
        output          awburst,
        output          awvalid,
        input           awready,

        output          wdata,
        output          wstrb,
        output          wlast,
        output          wvalid,
        input           wready,

        input           bid,
        input           bresp,
        input           bvalid,
        output          bready,

        output          arid,
        output          araddr,
        output          arlen,
        output          arsize,
        output          arburst,
        output          arvalid,
        input           arready,

        input           rid,
        input           rdata,
        input           rresp,
        input           rlast,
        input           rvalid,
        output          rready
    );


    // axi 从设备
    modport slave 
    (
        input           awid,
        input           awaddr,
        input           awlen,
        input           awsize,
        input           awburst,
        input           awvalid,
        output          awready,

        input           wdata,
        input           wstrb,
        input           wlast,
        input           wvalid,
        output          wready,

        output          bid,
        output          bresp,
        output          bvalid,
        input           bready,

        input           arid,
        input           araddr,
        input           arlen,
        input           arsize,
        input           arburst,
        input           arvalid,
        output          arready,

        output          rid,
        output          rdata,
        output          rresp,
        output          rlast,
        output          rvalid,
        input           rready
    );

endinterface // axi_if

`endif // DARCH_AXI_INTERFACE
