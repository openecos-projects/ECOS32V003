module darch_icache
(
    input   logic               clock,
    input   logic               reset,

    // ifu 请求信号
    input   logic               fih_valid,      // 握手后应拉低至少1周期
    output  logic               ihf_ready,
    input   logic   [31:0]      fih_addr,
    output  logic   [31:0]      ihf_inst,
    output  logic               ihf_err,        // 取指异常，当 ifu 握手时有效

    // icache 取指信号
    // rsign 一直为 0
    output  logic               iha_rvalid,
    input   logic               aih_rready,
    input   logic   [31:0]      aih_rdata,
    output  logic   [31:0]      iha_raddr,
    output  logic   [7:0]       iha_rlen,
    output  logic               iha_rburst,
    output  logic   [1:0]       iha_rmask,
    input   logic               aih_rerr,       // 每次握手都会更新

    input   logic               icache_fence,   // 异常刷新时同时刷新 icache

    input   logic               err_refresh
);

//-----------------------------------------------------------------
// Key Params
//-----------------------------------------------------------------

    // 注意：此参数为 2^N (N = BLOCK_INSTS)，应 <= 8
    parameter BLOCK_INSTS   = 4;

    // 有几个 block，依旧是 2^N (N = BLOCK_NUMS)
    parameter BLOCK_NUMS    = 2;

    // 配置是否为突发传输
    parameter bit ICACHE_BURST = 1'b1;

//-----------------------------------------------------------------
// Local Params
//-----------------------------------------------------------------

    // 直接相联映射
    // | tag | index | offset | 共 32 位
    // 设 BLOCK_INSTS 为 n，BLOCK_NUMS 为 m
    // offset   :: n+1      :   0
    // index    :: m+n+1    :   n+2
    // tag      :: 31       :   m+n+2

    // 地址前缀长度
    localparam TAG_LEN      = 32 - BLOCK_INSTS - BLOCK_NUMS - 2;

    // 每个 block 可存储指令数
    localparam BLOCK_SIZE   = (1 << BLOCK_INSTS);

    // icache 拥有的 block 数
    localparam BLOCK_COUNT  = (1 << BLOCK_NUMS);

    // index 位号
    localparam INDEX_HIGH   = BLOCK_INSTS + BLOCK_NUMS + 1;
    localparam INDEX_LOW    = BLOCK_INSTS + 2;

    // icache 工作状态
    typedef enum logic [1:0] {
        ICAH_IDLE,
        ICAH_READ
    } icache_work_t;

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    // 请求 addr 分解参数
    logic   [BLOCK_NUMS - 1 : 0]    m_ifu_index;
    logic   [TAG_LEN - 1 : 0]       m_ifu_tag;
    logic   [BLOCK_INSTS - 1 : 0]   m_ifu_offset;

    // 是否命中
    logic                           m_hit;

    // 指令缓存空间
    reg     [31:0]                  m_blocks    [0 : BLOCK_COUNT - 1] [0 : BLOCK_SIZE - 1];

    // 指令前缀标志缓存
    reg     [TAG_LEN - 1 : 0]       m_tags      [0 : BLOCK_COUNT - 1];

    // 指令是否有效，用于指示取指完成
    reg     [BLOCK_SIZE - 1 : 0]    m_ivalids   [0 : BLOCK_COUNT - 1];
    // 指令是否有效，用于指示读取错误
    reg     [BLOCK_SIZE - 1 : 0]    m_ierrors   [0 : BLOCK_COUNT - 1];

    // 指令块是否有效，优先级更高
    reg     [BLOCK_COUNT - 1 : 0]   m_tag_valids;

    icache_work_t                   m_icache_stat;
    reg                             m_icache_work;
    reg     [31:0]                  m_icache_addr;

    // 传输时计数
    reg     [BLOCK_INSTS - 1 : 0]   m_icache_cnt;
    logic   [BLOCK_INSTS - 1 : 0]   m_icache_rlen;

    // 正在获取的 block 组的 tag，自 icache addr 切出
    logic   [TAG_LEN -1 : 0]        m_work_tag;
    logic   [BLOCK_NUMS - 1 : 0]    m_work_index;

    // 在工作时命中
    logic                           m_work_hit;

    // 返回信号数据
    logic                           m_ifu_ready;

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    // ifu
    always_comb begin
        ihf_inst    =   m_blocks[m_ifu_index][m_ifu_offset];
        ihf_ready   =   m_ifu_ready && !err_refresh && !icache_fence;
        ihf_err     =   m_ierrors[m_ifu_index][m_ifu_offset];
    end


    // arbiter
    always_comb begin
        iha_rvalid   =   m_icache_work;
        iha_raddr    =   m_icache_addr;
        iha_rlen     =   ICACHE_BURST ? 8'(m_icache_rlen) : '0;
        iha_rburst   =   ICACHE_BURST;
        iha_rmask    =   2'b10;
    end

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    // ifu 参数分解
    always_comb begin
        m_ifu_index     =   fih_addr[INDEX_HIGH : INDEX_LOW];
        m_ifu_tag       =   fih_addr[31 : INDEX_HIGH + 1];
        m_ifu_offset    =   fih_addr[BLOCK_INSTS + 1 : 2];
    end


    // icache 工作时
    always_comb begin
        m_work_tag      =   m_icache_addr[31 : INDEX_HIGH + 1];
        m_work_index    =   m_icache_addr[INDEX_HIGH : INDEX_LOW];

        m_icache_rlen   =   BLOCK_SIZE - 1;
    end


    // 命中判断
    always_comb begin
        // tag 相同且 tag 有效为命中
        m_hit       =   (m_ifu_tag == m_tags[m_ifu_index]) && m_tag_valids[m_ifu_index];
        m_work_hit  =   m_icache_work && (m_work_tag == m_ifu_tag) && (m_work_index == m_ifu_index)
                        && m_ivalids[m_ifu_index][m_ifu_offset];
        m_ifu_ready =   fih_valid && (m_hit || m_work_hit);
    end

//-----------------------------------------------------------------
// State Machine
//-----------------------------------------------------------------

    always_ff @(posedge clock) begin
        if (reset || icache_fence) begin
            m_icache_stat <= ICAH_IDLE;
            m_icache_work <= 1'b0;
            m_icache_addr <= '0;
            m_icache_cnt <= '0;
            m_tag_valids <= '{default: '0};
            m_ierrors <= '{default: '0};
            m_ivalids <= '{default: '0};
        end
        else begin
            case (m_icache_stat)
                ICAH_IDLE : begin
                    if (fih_valid && !m_hit) begin
                        m_icache_work <= 1'b1;
                        m_icache_addr <= {fih_addr[31:INDEX_LOW], {INDEX_LOW{1'b0}}};
                        m_tag_valids[m_ifu_index] <= '0;
                        m_ivalids[m_ifu_index] <= '0;
                        m_icache_cnt <= '0;
                        m_tags[m_ifu_index] <= m_ifu_tag;
                        m_icache_stat <= ICAH_READ;
                    end
                end

                ICAH_READ : begin
                    if (iha_rvalid && aih_rready) begin
                        m_blocks[m_work_index][m_icache_cnt] <= aih_rdata;
                        m_icache_cnt <= m_icache_cnt + 1'd1;
                        m_ivalids[m_work_index][m_icache_cnt] <= 1'b1;
                        m_ierrors[m_work_index][m_icache_cnt] <= aih_rerr;

                        if (m_icache_cnt == m_icache_rlen) begin
                            m_icache_stat <= ICAH_IDLE;
                            m_icache_work <= 1'b0;
                            m_tag_valids[m_work_index] <= 1'b1;
                        end

                        if (!iha_rburst) m_icache_addr <= m_icache_addr + 32'd4;
                    end
                end

                default : m_icache_stat <= ICAH_IDLE;
            endcase
        end
    end

endmodule
