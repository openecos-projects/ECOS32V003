import darch_decode_pkg::*;

module darch_pmc 
(
    input   logic           clock,
    input   logic           rst_n,
    
    // 指令信号 :: abt exu handshake
    // 不可表述指令完成，用于记录指令数量
    input   logic           inst_ok,
    input   logic           inst_mok,   // 访存指令访存完成，用于记录访存周期
    input   logic           inst_jmp,   // 是否触发跳转
    input   logic   [6:0]   inst_type,  // 指令类型
    
    axi_if.slave            axi_s
);
    
//-----------------------------------------------------------------
// Params
//-----------------------------------------------------------------

    parameter PMC_BASE_ADDR   = 32'hE0002000;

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

    reg             m_working;      // 工作标识
    reg             m_stop;         // 暂停计数
    reg             m_mem_cnt;      // 开始访存计数

    reg     [63:0]  m_cycle;        // 周期总数
    reg     [63:0]  m_inst;         // 指令总数

    reg     [31:0]  m_mem_visit;    // 访存指令数
    reg     [63:0]  m_mem_cycle;    // 访存周期数

    reg     [31:0]  m_branch;       // 分支指令次数
    reg     [31:0]  m_bjmp_num;     // 预测失败次数（分支跳转）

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

    // mtime mtimecmp 寄存器读
    always_ff @(posedge clock) begin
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
                    rd_data <= rd_addr == PMC_BASE_ADDR     ? 32'(m_working)  :
                               rd_addr == PMC_BASE_ADDR + 4 ? m_cycle[31:0] :
                               rd_addr == PMC_BASE_ADDR + 8 ? m_cycle[63:32] :
                               rd_addr == PMC_BASE_ADDR + 12 ? m_inst[31:0] :
                               rd_addr == PMC_BASE_ADDR + 16 ? m_inst[63:32] :
                               rd_addr == PMC_BASE_ADDR + 20 ? m_mem_visit :
                               rd_addr == PMC_BASE_ADDR + 24 ? m_mem_cycle[31:0] :
                               rd_addr == PMC_BASE_ADDR + 28 ? m_mem_cycle[63:32] :
                               rd_addr == PMC_BASE_ADDR + 32 ? m_branch : 
                               rd_addr == PMC_BASE_ADDR + 36 ? m_bjmp_num : '0;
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


    always_ff @(posedge clock) begin
        if (!rst_n) begin
            wstat <= WT_IDLE;
            m_working <= 1'b0;
            m_stop <= 1'b0;
            wt_awready <= 1'b0;
            wt_wready <= 1'b0;
            wt_bvalid <= 1'b0;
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
                        if (wt_addr == PMC_BASE_ADDR) begin
                            m_stop <= axi_s.wdata[1];
                            m_working <= axi_s.wdata[0];
                        end

                        wt_wready <= 1'b0;
                        wt_bvalid <= 1'b1;
                        wstat <= WT_DONE;
                    end
                end

                WT_DONE : begin
                    wstat <= WT_IDLE;
                    wt_bvalid <= 1'b0;
                end

                default: wstat <= WT_IDLE; 
            endcase
        end
    end


    always_ff @(posedge clock) begin
        if (!rst_n || !m_working) begin
            m_inst <= '0;
            m_mem_visit <= '0;
            m_mem_cycle <= '0;
            m_branch <= '0;
            m_bjmp_num <= '0;
        end
        else if (m_mem_cnt) begin
            // 访存周期数记录
            m_mem_cycle <= m_mem_cycle + 64'd1;
            m_mem_cnt <= ~inst_mok;
        end
        else if (inst_ok && !m_stop) begin
            // 指令生命周期即将结束
            case (idu_opcode_t'(inst_type))
                IDU_LOAD, IDU_STORE : begin
                    m_mem_visit <= m_mem_visit + 32'd1;
                    m_mem_cnt <= 1'b1;
                end

                IDU_BRANCH : begin
                    m_branch <= m_branch + 32'd1;
                    m_bjmp_num <= m_bjmp_num + 32'(inst_jmp);
                end

                // 消除 lint 警告
                IDU_AUIPC, IDU_JAL, IDU_JALR, IDU_LUI, IDU_MISCMEM, IDU_SYSTEM,
                IDU_OPIMM, IDU_OP: ;
                default: ;
            endcase

            m_inst <= m_inst + 64'd1;
        end
    end


    always_ff @(posedge clock) begin
        if (!rst_n || !m_working)
            m_cycle <= '0;
        else if (!m_stop)
            m_cycle <= m_cycle + 64'd1;
    end

endmodule
