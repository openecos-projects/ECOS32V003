// 设基地址 0xE1000000
// priority         0xE1000000 ~ 0xE1001000
//      [0xE1000000 + 4 * ID]  (ID >= 1)
// pending          0xE1001000
// enable           0xE1002000
// threshold        0xE1200000
// claim/complete   0xE1200004

module darch_plic # 
(
    // 外设中断数量
    parameter int unsigned SRC_NUM = 32,

    // 优先级位宽
    parameter LEVEL_WIDTH = 3,

    // plic 基地址
    parameter PLIC_ADDR = 32'hE1000000
)
(
    input   logic                       clock,
    input   logic                       reset,

    input   logic   [SRC_NUM -1 : 0]    irq_src,    // 外部中断源
    output  logic                       irq_cpu,    // CPU->CSR->MIP->MEIP 

    axi_if.slave                        axi_s
);

//-----------------------------------------------------------------
// Local Params
//-----------------------------------------------------------------

    // 存储中断编号需要的二进制位
    localparam int ID_WIDTH = $clog2(SRC_NUM);

    // 防止烦人的黄色警告
    localparam logic [SRC_NUM - 1 : 0] M_ONE = 1;

    // 寄存器地址 A = addr; AE = addr end
    localparam logic [31:0] PRIORITY_A  = PLIC_ADDR;
    localparam logic [31:0] PRIORITY_AE = PRIORITY_A + SRC_NUM * 4;
    localparam logic [31:0] PENDING_A   = PLIC_ADDR + 32'h1000;
    localparam logic [31:0] ENABLE_A    = PLIC_ADDR + 32'h2000;
    localparam logic [31:0] THRESHOLD_A = PLIC_ADDR + 32'h200000;
    localparam logic [31:0] CLA_COM_A   = PLIC_ADDR + 32'h200004;


//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    reg     [SRC_NUM - 1 : 0]       m_pending;      // 中断挂起
    reg     [SRC_NUM - 1 : 0]       m_enable;       // 中断使能
    reg     [SRC_NUM - 1 : 0]       m_busy;         // 禁止写入 pending

    logic   [SRC_NUM - 1 : 0]       m_accept;       // 标志可 pending 的中断位
    logic   [SRC_NUM - 1 : 0]       m_claim_msk;    // 待领取 id 掩码
    logic   [SRC_NUM - 1 : 0]       m_complete_msk; // 处理完成的 id 掩码

    // 优先级
    reg     [LEVEL_WIDTH - 1 : 0]   m_priority   [SRC_NUM - 1 : 0];
    reg     [LEVEL_WIDTH - 1 : 0]   m_threshold;    // 阈值
    logic   [LEVEL_WIDTH - 1 : 0]   m_max_level;    // 临时存放最高优先级

    logic   [ID_WIDTH - 1 : 0]      m_claim;        // 仲裁结果
    reg     [ID_WIDTH - 1 : 0]      m_complete;     // cpu 处理完成的通知

    logic                           m_claim_rd;     // 本次读取为 cliam
    logic                           m_complete_wt;  // 本次写入为 complete

    // axi 链路
    reg     [31:0]                  m_rdata;
    reg                             m_rvalid;

    reg     [31:0]                  m_awaddr;
    reg                             m_wready;
    reg                             m_bvalid;

//-----------------------------------------------------------------
// Function
//-----------------------------------------------------------------

    // 获取优先级下标
    function automatic logic [ID_WIDTH - 1 : 0] priority_index(input logic [31:0] addr);
        priority_index =  ID_WIDTH'((addr - PRIORITY_A) >> 2);
    endfunction


    // 读寄存器
    function automatic logic [31:0] read_reg(input logic [31:0] addr);
        read_reg = '0;
        if (addr[1:0] == 2'b00) begin
            if (addr > PRIORITY_A && addr < PRIORITY_AE) begin
                // 计算下标(地址 0 4 8 :: 下标 0 1 2)
                read_reg = 32'(m_priority[priority_index(addr)]);
            end
            else if (addr == PENDING_A) read_reg = m_pending;
            else if (addr == ENABLE_A) read_reg = m_enable;
            else if (addr == THRESHOLD_A) read_reg = 32'(m_threshold);
            else if (addr == CLA_COM_A) read_reg = 32'(m_claim);
        end
    endfunction

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    always_comb begin
        irq_cpu = (m_max_level > m_threshold) && (m_claim != 0);

        axi_s.arready = !m_rvalid;
        axi_s.rdata = m_rdata;
        axi_s.rvalid = m_rvalid;
        axi_s.rlast = m_rvalid;
        axi_s.rid = '0;
        axi_s.rresp = '0;

        axi_s.awready = !m_wready && !m_bvalid;
        axi_s.wready = m_wready;
        axi_s.bid = 0;
        axi_s.bresp = 0;
        axi_s.bvalid = m_bvalid;
    end

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    always_comb begin
        // 拒绝已经 pending 的源继续产生中断
        m_accept = {irq_src[SRC_NUM - 1 : 1], 1'b0} & ~m_busy;

        m_claim_rd = axi_s.arvalid && axi_s.arready && axi_s.araddr == CLA_COM_A;
        m_complete_wt = axi_s.bvalid && axi_s.bready && m_awaddr == CLA_COM_A;
        
        m_claim_msk = (m_claim_rd && m_claim != 0) ? (M_ONE << m_claim) : '0;
        m_complete_msk = (m_complete_wt && m_complete != 0) ? (M_ONE << m_complete) : '0;
    end


    // 仲裁循环
    always_comb begin
        m_claim = '0;
        m_max_level = '0;

        // 本质上是一堆 mux
        for (int unsigned i = 1; i < SRC_NUM; i++) begin
            if (m_enable[i] && (m_priority[i] > m_max_level) && m_pending[i]) begin
                m_claim = ID_WIDTH'(i);
                m_max_level = m_priority[i];
            end
        end
    end

//-----------------------------------------------------------------
// Temporal Logic
//-----------------------------------------------------------------

    always_ff @(posedge clock) begin
        if (reset) begin
            m_pending <= '0;
            m_busy    <= '0;
        end else begin
            // 将 claim 的中断 pending 拉低，但不允许再次 pending
            m_pending <= (m_pending & ~m_claim_msk) | m_accept;

            // 将完成的中断标志为空闲
            //  ~(m_complete_msk & ~m_pending) 防止未被领取的 pending 被 complete
            m_busy    <= (m_busy & ~(m_complete_msk & ~m_pending)) | m_accept;
        end
    end


    // axi 读操作
    always_ff @(posedge clock) begin
        if (reset) begin
            m_rdata <= '0;
            m_rvalid <= 1'b0;
        end
        else if (axi_s.arvalid && axi_s.arready && !m_rvalid) begin
            m_rdata <= read_reg(axi_s.araddr);
            m_rvalid <= 1'b1;
        end
        else if (m_rvalid && axi_s.rready) begin
            m_rvalid <= 1'b0;
        end
    end


    // axi 写操作
    always_ff @(posedge clock) begin
        if (reset) begin
            m_wready <= 1'b0;
            m_awaddr <= '0;
            m_enable <= '0;
            m_threshold <= '0;
            for (int unsigned i = 0; i < SRC_NUM; i++) begin
                m_priority[i] <= '0;
            end
            m_bvalid <= 1'b0;
            m_complete <= '0;
        end
        else if (axi_s.awvalid && axi_s.awready) begin
            m_wready <= 1'b1;
            m_awaddr <= axi_s.awaddr;
        end
        else if (axi_s.wvalid && axi_s.wready && !m_bvalid) begin
            if (m_awaddr == CLA_COM_A)
                m_complete <= axi_s.wdata[ID_WIDTH - 1 : 0];
            else if (m_awaddr == ENABLE_A) 
                m_enable <= axi_s.wdata[SRC_NUM - 1 : 0];
            else if (m_awaddr == THRESHOLD_A)
                m_threshold <= axi_s.wdata[LEVEL_WIDTH - 1 : 0];
            else if (m_awaddr > PRIORITY_A && m_awaddr < PRIORITY_AE) begin
                m_priority[priority_index(m_awaddr)] <= axi_s.wdata[LEVEL_WIDTH - 1 : 0];
            end

            m_wready <= 1'b0;
            m_bvalid <= 1'b1;
        end
        else if (axi_s.bvalid && axi_s.bready) begin
            m_bvalid <= 1'b0;
            m_awaddr <= '0;            
        end
    end

endmodule
