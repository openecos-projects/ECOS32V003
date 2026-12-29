module darch_clint
(
    input   logic       sys_clk,
    input   logic       rst_n,

    output  logic       clint_sip,
    output  logic       clint_tip,

    axi_if.slave        axi_s
);

//-----------------------------------------------------------------
// Params
//-----------------------------------------------------------------

    parameter SYS_CLOCK_MHZ     = 32'd100;
    parameter CLINT_BASE_ADDR   = 32'hE0001000;
    
//-----------------------------------------------------------------
// Local Params
//-----------------------------------------------------------------

    // axi 读状态
    typedef enum logic [2:0] {  
        RD_IDLE = 3'd0,
        RD_DATA,
        RD_DONE
    } rd_stat_t;

    // axi 写状态
    typedef enum logic [2:0] {  
        WT_IDLE = 3'd0,
        WT_DATA,
        WT_DONE
    } wt_stat_t;

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    reg     [63:0]  mtime;
    reg     [31:0]  mtimecmp_hi;
    reg     [31:0]  mtimecmp_lo;
    reg             msip;

    // axi 读通道寄存器
    rd_stat_t       rstat;
    reg             rd_arready;
    reg             rd_rvalid;
    reg     [31:0]  rd_addr;
    reg     [31:0]  rd_data;

    // axi 写通道寄存器
    wt_stat_t       wstat;
    reg             wt_awready;
    reg             wt_wready;
    reg             wt_bvalid;
    reg     [31:0]  wt_addr;


//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    always_comb begin
        clint_tip       = mtime >= {mtimecmp_hi, mtimecmp_lo};
        clint_sip       = msip;
    end


    // axi 读信号
    always_comb begin
        axi_s.arready    = rd_arready;
        axi_s.rvalid     = rd_rvalid;
        axi_s.rdata      = rd_data;
        axi_s.rlast      = rd_rvalid;
        axi_s.rresp      = '0;
        axi_s.rid        = 4'd0;
    end


    // axi 写信号
    always_comb begin
        axi_s.awready = wt_awready;
        axi_s.wready  = wt_wready;
        axi_s.bvalid  = wt_bvalid;
        axi_s.bid     = '0;
        axi_s.bresp   = 2'b00;     
    end

//-----------------------------------------------------------------
// Temporal Logic
//-----------------------------------------------------------------

`ifndef DARCH_CLINT_USE_DPI
    // 每 SYS_CLOCK_MHZ 个系统时钟周期递增一次，mtime 计时频率为 1 MHz。
    localparam CLINT_LATENCY = SYS_CLOCK_MHZ - 1;
    reg [31:0] latency;

    always_ff @(posedge sys_clk) begin
        if (!rst_n) begin
            latency <= '0;
            mtime <= '0;
        end
        else if (latency == CLINT_LATENCY) begin
            mtime <= mtime + 64'd1;
            latency <= '0;
        end
        else 
            latency <= latency + 32'd1;
    end
`else
    // 仅在仿真显式启用 DPI-C 时使用软件时间源。
    import "DPI-C" function longint sim_clint_update();

    always_ff @(posedge sys_clk) begin
        if (!rst_n) begin
            mtime <= '0;
        end
        else begin
            mtime <= unsigned'(sim_clint_update());
        end
    end
`endif
    
    // mtime mtimecmp 寄存器读
    always_ff @(posedge sys_clk) begin
        if (!rst_n) begin
            rstat <= RD_IDLE;
            rd_arready <= 1'b0;
            rd_data <= '0;
            rd_rvalid <= '0;
            rd_addr <= '0;
        end
        else begin
            case (rstat)
                RD_IDLE : begin
                    if (axi_s.arvalid) begin
                        rd_arready <= 1'b1;
                        rd_addr <= axi_s.araddr;
                        rstat <= RD_DATA;
                    end
                    else begin
                        rd_arready <= 1'b0;
                        rd_data <= '0;
                        rd_rvalid <= '0;
                        rd_addr <= '0;
                    end
                end

                RD_DATA : begin
                    rd_arready <= 1'b0;
                    rd_rvalid <= 1'b1;
                    rd_data <= rd_addr == CLINT_BASE_ADDR     ? mtime[31:0]  :
                               rd_addr == CLINT_BASE_ADDR + 4 ? mtime[63:32] :
                               rd_addr == CLINT_BASE_ADDR + 8 ? mtimecmp_lo :
                               rd_addr == CLINT_BASE_ADDR + 12 ? mtimecmp_hi :
                               rd_addr == CLINT_BASE_ADDR + 16 ? 32'(msip) : '0;
                    rstat <= RD_DONE;
                end 

                RD_DONE : begin
                    if (axi_s.rvalid && axi_s.rready) begin
                        rstat <= RD_IDLE;
                        rd_rvalid <= 1'b0;
                    end
                end

                default: rstat <= RD_IDLE; 
            endcase
        end
    end


    always_ff @(posedge sys_clk) begin
        if (!rst_n) begin
            wstat <= WT_IDLE;
            wt_awready <= 1'b0;
            wt_wready <= 1'b0;
            wt_bvalid <= 1'b0;
            msip <= 1'b0;
            mtimecmp_hi <= '1;
            mtimecmp_lo <= '1;
        end
        else begin
            case (wstat)
                WT_IDLE : begin
                    if (axi_s.awvalid) begin
                        wstat <= WT_DATA;
                        wt_awready <= 1'b1;
                        wt_wready <= 1'b1;
                        wt_addr <= axi_s.awaddr;
                    end
                    else begin
                        wt_awready <= 1'b0;
                        wt_wready <= 1'b0;
                        wt_bvalid <= 1'b0;
                    end
                end

                WT_DATA : begin
                    wt_awready <= 1'b0;
                    if (axi_s.wvalid) begin
                        if (wt_addr == CLINT_BASE_ADDR + 8)
                            mtimecmp_lo <= axi_s.wdata;
                        else if (wt_addr == CLINT_BASE_ADDR + 12)
                            mtimecmp_hi <= axi_s.wdata;
                        else if (wt_addr == CLINT_BASE_ADDR + 16)
                            msip <= axi_s.wdata[0];

                        wt_wready <= 1'b0;
                        wt_bvalid <= 1'b1;
                        wstat <= WT_DONE;
                    end
                end

                WT_DONE : begin
                    if (axi_s.bvalid && axi_s.bready) begin
                        wstat <= WT_IDLE;
                        wt_bvalid <= 1'b0;
                    end
                end

                default: wstat <= WT_IDLE; 
            endcase
        end
    end

endmodule
