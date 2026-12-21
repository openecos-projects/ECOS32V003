module axi_mux_s
(
    input               rconn,
    input               wconn,
    axi_if.slave        axi_out,
    axi_if.master       axi_ina,
    axi_if.master       axi_inb
);

    always_comb begin
        if (rconn) begin
            axi_ina.arid      = axi_out.arid;
            axi_ina.araddr    = axi_out.araddr;
            axi_ina.arlen     = axi_out.arlen;
            axi_ina.arsize    = axi_out.arsize;
            axi_ina.arburst   = axi_out.arburst;
            axi_ina.arvalid   = axi_out.arvalid;

            axi_ina.rready    = axi_out.rready;
            
            axi_inb.arid      = '0;
            axi_inb.araddr    = '0;
            axi_inb.arlen     = '0;
            axi_inb.arsize    = '0;
            axi_inb.arburst   = '0;
            axi_inb.arvalid   = '0;

            axi_inb.rready    = '0;
        end
        else begin
            axi_inb.arid      = axi_out.arid;
            axi_inb.araddr    = axi_out.araddr;
            axi_inb.arlen     = axi_out.arlen;
            axi_inb.arsize    = axi_out.arsize;
            axi_inb.arburst   = axi_out.arburst;
            axi_inb.arvalid   = axi_out.arvalid;

            axi_inb.rready    = axi_out.rready;
            
            axi_ina.arid      = '0;
            axi_ina.araddr    = '0;
            axi_ina.arlen     = '0;
            axi_ina.arsize    = '0;
            axi_ina.arburst   = '0;
            axi_ina.arvalid   = '0;

            axi_ina.rready    = '0;
        end
        
        axi_out.arready   = rconn ? axi_ina.arready  : axi_inb.arready;

        axi_out.rid       = rconn ? axi_ina.rid      : axi_inb.rid;
        axi_out.rdata     = rconn ? axi_ina.rdata    : axi_inb.rdata;
        axi_out.rresp     = rconn ? axi_ina.rresp    : axi_inb.rresp;
        axi_out.rlast     = rconn ? axi_ina.rlast    : axi_inb.rlast;
        axi_out.rvalid    = rconn ? axi_ina.rvalid   : axi_inb.rvalid;
    end

    always_comb begin
        if (wconn) begin
            axi_ina.awid      = axi_out.awid;
            axi_ina.awaddr    = axi_out.awaddr;
            axi_ina.awlen     = axi_out.awlen;
            axi_ina.awsize    = axi_out.awsize;
            axi_ina.awburst   = axi_out.awburst;
            axi_ina.awvalid   = axi_out.awvalid;
            
            axi_ina.wdata     = axi_out.wdata;
            axi_ina.wstrb     = axi_out.wstrb;
            axi_ina.wlast     = axi_out.wlast;
            axi_ina.wvalid    = axi_out.wvalid;
            
            axi_ina.bready    = axi_out.bready;

            axi_inb.awid      = '0;
            axi_inb.awaddr    = '0;
            axi_inb.awlen     = '0;
            axi_inb.awsize    = '0;
            axi_inb.awburst   = '0;
            axi_inb.awvalid   = '0;
            
            axi_inb.wdata     = '0;
            axi_inb.wstrb     = '0;
            axi_inb.wlast     = '0;
            axi_inb.wvalid    = '0;
        
            axi_inb.bready    = '0;
        end
        else begin
            axi_inb.awid      = axi_out.awid;
            axi_inb.awaddr    = axi_out.awaddr;
            axi_inb.awlen     = axi_out.awlen;
            axi_inb.awsize    = axi_out.awsize;
            axi_inb.awburst   = axi_out.awburst;
            axi_inb.awvalid   = axi_out.awvalid;

            axi_inb.wdata     = axi_out.wdata;
            axi_inb.wstrb     = axi_out.wstrb;
            axi_inb.wlast     = axi_out.wlast;
            axi_inb.wvalid    = axi_out.wvalid;            
        
            axi_inb.bready    = axi_out.bready;

            axi_ina.awid      = '0;
            axi_ina.awaddr    = '0;
            axi_ina.awlen     = '0;
            axi_ina.awsize    = '0;
            axi_ina.awburst   = '0;
            axi_ina.awvalid   = '0;
            
            axi_ina.wdata     = '0;
            axi_ina.wstrb     = '0;
            axi_ina.wlast     = '0;
            axi_ina.wvalid    = '0;
        
            axi_ina.bready    = '0;
        end
        
        axi_out.awready   = wconn ? axi_ina.awready  : axi_inb.awready;

        axi_out.wready    = wconn ? axi_ina.wready   : axi_inb.wready;
        
        axi_out.bid       = wconn ? axi_ina.bid      : axi_inb.bid;
        axi_out.bresp     = wconn ? axi_ina.bresp    : axi_inb.bresp;
        axi_out.bvalid    = wconn ? axi_ina.bvalid   : axi_inb.bvalid;
    end


endmodule
