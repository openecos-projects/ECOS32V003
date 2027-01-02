// darch load sotre unit
// 注意：只会发送 addr & ~3 的地址请求
module darch_lsu
(
    input   logic               clock,
    input   logic               reset,      // 高电平有效

    input   logic               al_rvalid,     // 请求期间需要一直拉高
    output  logic               la_rready,     // 下个数据或停止
    output  logic   [31:0]      la_rdata,      // al_rvalid & la_rready 时切换下个数据
    input   logic   [31:0]      al_raddr,      // la_rready 为高的一个周期有效
    input   logic   [7:0]       al_rlen,       // 突发长度，传输时需保持不变
    input   logic               al_rburst,     // 是否突发传输，仅支持递增突发
    input   logic   [1:0]       al_rmask,
    output  logic               la_rerr,       // 错误信号，每次 al_rvalid & la_rready 时均需判断

    input   logic               al_rsign,      // 非 lbu lhu 时置高

    input   logic               al_wvalid,     // 请求期间需要一直拉高
    output  logic               la_wready,     // 下个数据或停止
    input   logic   [31:0]      al_wdata,      // al_wvalid & la_wready 时切换下个数据或结束
    input   logic   [31:0]      al_waddr,      // 同 al_raddr
    input   logic   [7:0]       al_wlen,       // 突发长度，传输时需保持不变
    input   logic               al_wburst,     // 同 al_rburst
    input   logic   [1:0]       al_wmask,
    output  logic               la_werr,       // 错误信号，la_wfinish 置高时均需判断

    output  logic               la_wfinish,    // 写结束信号

    axi_if.master               axi_m
);

//-----------------------------------------------------------------
// Local Params
//-----------------------------------------------------------------

    // axi 写状态
    typedef enum logic [1:0] {
        WT_START = 2'd0,
        WT_DONE
    } wt_stat_t;

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    reg             m_arkey;
    logic   [2:0]   m_arsize;
    logic           m_rhandshake;
    logic   [7:0]   m_arlen;
    logic   [31:0]  m_roffset;
    logic   [31:0]  m_rdata;

    wt_stat_t       m_wstat;

    reg             m_awkey;
    reg             m_wkey;
    logic   [2:0]   m_awsize;
    logic   [7:0]   m_awlen;
    logic   [31:0]  m_woffset;
    logic   [3:0]   m_wstrb;
    reg     [7:0]   m_wcnt;
    logic           m_wlast;
    logic           m_whandshake;

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    assign  la_rready      = m_rhandshake;
    assign  la_rerr        = axi_m.rresp[1] & m_rhandshake;
    assign  la_rdata       = m_rdata;

    assign  la_wready      = m_whandshake;
    assign  la_wfinish     = axi_m.bvalid & axi_m.bready;
    assign  la_werr        = axi_m.bresp[1] & la_wfinish;

    always_comb begin
        axi_m.arid      = 4'd0;
        axi_m.arvalid   = al_rvalid & !m_arkey;
        axi_m.araddr    = {al_raddr[31:2], 2'b0};
        axi_m.arsize    = m_arsize;
        axi_m.arlen     = m_arlen;
        axi_m.arburst   = {1'b0, al_rburst};
        axi_m.rready    = 1'b1;

        axi_m.awid      = 4'd0;
        axi_m.awvalid   = al_wvalid & !m_awkey;
        axi_m.awaddr    = {al_waddr[31:2], 2'b0};
        axi_m.awsize    = m_awsize;
        axi_m.awlen     = m_awlen;
        axi_m.awburst   = {1'b0, al_wburst};
        axi_m.wvalid    = al_wvalid & !m_wkey;
        axi_m.wdata     = m_woffset;
        axi_m.wstrb     = m_wstrb;
        axi_m.wlast     = m_wlast;
        axi_m.bready    = 1'b1;
    end

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    always_comb begin
        m_rhandshake    = axi_m.rvalid & axi_m.rready;
        m_arlen         = al_rburst ? al_rlen : '0;
        m_whandshake    = axi_m.wvalid & axi_m.wready;
        m_awlen         = al_wburst ? al_wlen : '0;
        m_wlast         = m_wcnt == m_awlen;
    end

    // read 数据处理
    always_comb begin
        case (al_raddr[1:0])
            2'b00: m_roffset = axi_m.rdata;
            2'b01: m_roffset = axi_m.rdata >> 8;
            2'b10: m_roffset = axi_m.rdata >> 16;
            2'b11: m_roffset = axi_m.rdata >> 24;
            default:;
        endcase

        case (al_rmask)
            2'b00: begin
                m_arsize = 3'b000;
                m_rdata = {{24{m_roffset[7] & al_rsign}}, m_roffset[7:0]};
            end
            2'b01: begin
                m_arsize = 3'b001;
                m_rdata = {{16{m_roffset[15] & al_rsign}}, m_roffset[15:0]};
            end
            2'b10: begin
                m_arsize = 3'b010;
                m_rdata = m_roffset;
            end
            2'b11: begin
                m_arsize = 3'b000;
                m_rdata = 32'b0;
            end
            default:;
        endcase
    end


    // write 数据处理
    always_comb begin
        case (al_waddr[1:0])
            2'b00: m_woffset = al_wdata;
            2'b01: m_woffset = al_wdata << 8;
            2'b10: m_woffset = al_wdata << 16;
            2'b11: m_woffset = al_wdata << 24;
            default:;
        endcase

        case (al_wmask)
            2'b00: begin
                m_wstrb = 4'b0001 << al_waddr[1:0];
                m_awsize = 3'b000;
            end
            2'b01: begin
                m_wstrb = al_waddr[1] ? 4'b1100 : 4'b0011;
                m_awsize = 3'b001;
            end
            2'b10: begin
                m_wstrb = 4'b1111;
                m_awsize = 3'b010;
            end
            2'b11: begin
                m_wstrb = 4'h0;
                m_awsize = 3'b000;
            end
            default:;
        endcase
    end

//-----------------------------------------------------------------
// State Machine
//-----------------------------------------------------------------

    // axi 读状态机
    always_ff @(posedge clock) begin
        if (reset) begin
            m_arkey <= 1'b0;
        end
        else begin
            if (axi_m.arvalid && axi_m.arready) begin
                m_arkey <= 1'b1;
            end

            if (m_rhandshake && axi_m.rlast) begin
                m_arkey <= 1'b0;
            end
        end
    end


    // axi 写状态机
    always_ff @(posedge clock) begin
        if (reset) begin
            m_wstat <= WT_START;
            m_awkey <= 1'b0;
            m_wkey <= 1'b0;
            m_wcnt <= '0;
        end
        else begin
            // 写数据可能先于地址握手，进入 WT_DONE 后仍需记录地址握手
            if (axi_m.awvalid && axi_m.awready)
                m_awkey <= 1'b1;

            case (m_wstat)
                WT_START : begin
                    if (m_whandshake) begin
                        if (m_wlast) begin
                            m_wstat <= WT_DONE;
                            m_wkey <= 1'b1;
                            m_wcnt <= '0;
                        end
                        else m_wcnt <= m_wcnt + 8'd1;
                    end
                end

                WT_DONE : begin
                    if (la_wfinish) begin
                        m_wstat <= WT_START;
                        m_awkey <= 1'b0;
                        m_wkey <= 1'b0;
                    end
                end

                default: m_wstat <= WT_START;
            endcase
        end
    end

endmodule
