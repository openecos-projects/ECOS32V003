module darch_arbiter
(
    input   logic               clock,
    input   logic               reset,

    // lsu 访存信号
    output  logic               al_rvalid,
    input   logic               la_rready,
    input   logic   [31:0]      la_rdata,
    output  logic   [31:0]      al_raddr,
    output  logic   [7:0]       al_rlen,
    output  logic               al_rburst,
    output  logic   [1:0]       al_rmask,
    input   logic               la_rerr,
    output  logic               al_rsign,

    output  logic               al_wvalid,
    input   logic               la_wready,
    output  logic   [31:0]      al_wdata,
    output  logic   [31:0]      al_waddr,
    output  logic   [7:0]       al_wlen,
    output  logic               al_wburst,
    output  logic   [1:0]       al_wmask,
    input   logic               la_werr,
    input   logic               la_wfinish,

    // icache 取指信号
    // rsign 一直为 0
    input   logic               iha_rvalid,
    output  logic               aih_rready,
    output  logic   [31:0]      aih_rdata,
    input   logic   [31:0]      iha_raddr,
    input   logic   [7:0]       iha_rlen,
    input   logic               iha_rburst,
    input   logic   [1:0]       iha_rmask,
    output  logic               aih_rerr,

    // ---------------- exu 请求信号 ----------------
    // 以下为 [xxx_xxx_x] 后缀说明
    // e:enable  a:address  d:data  w:write  m:mask  s:sign
    // 使能      地址       数据    写否     掩码    符号

    // exu cpu 握手信号
    input   logic               ea_valid,
    output  logic               ae_ready,

    // exu load-use RAW 解锁通知
    output  logic               ae_wb_en,
    output  logic   [4:0]       ae_wb_gpr,

    // exu gpr 写回信息
    input   logic               ea_gpr_e,      // 当指令已识别异常，exu 不会置高
    input   logic   [4:0]       ea_gpr_a,
    input   logic   [31:0]      ea_gpr_d,

    // exu csr 写回信息
    input   logic               ea_csr_e,      // 当指令已识别异常，exu 不会置高
    input   logic   [11:0]      ea_csr_a,
    input   logic   [31:0]      ea_csr_d,

    // exu 内存操作信息
    input   logic               ea_mem_e,      // 当指令已识别异常，exu 不会置高
    input   logic               ea_mem_w,
    input   logic   [1:0]       ea_mem_m,
    input   logic               ea_mem_s,
    input   logic   [31:0]      ea_mem_a,      // 非访存指令时应为 '0
    input   logic   [31:0]      ea_mem_d,

    // 指令上下文信息 => exu 传入
    input   logic   [31:0]      ea_err_pc,     // 指令地址 PC，未发生异常时任然提供
    input   logic   [31:0]      ea_err_inst,   // 指令，未发生异常时任然提供
    input   logic   [3:0]       ea_err_code,   // 错误编号
    input   logic               ea_err_en,     // 错误使能
    input   logic               ea_err_ret,    // 陷阱返回

    // 跳转指令信号
    input   logic   [31:0]      ea_jmp_pc,     // 跳转 pc
    input   logic               ea_jmp_en,     // 跳转使能

    // fence 指令
    input   logic               ea_fencei,

    // 识别到有效的中断
    input   logic               ea_intr,       // exu 打包的中断信号

    // ---------------------------------------------

    // gpr 写回信息
    output  logic               ag_wen,
    output  logic   [4:0]       ag_waddr,
    output  logic   [31:0]      ag_wdata,

    // csr 写回信息
    output  logic               ac_wen,
    output  logic   [11:0]      ac_waddr,
    output  logic   [31:0]      ac_wdata,

    // ifu 更新信号
    output  logic               af_jmp,        // 将 jmp pc 更新为 pc
    output  logic   [31:0]      af_jmp_pc,     // 不为 0 时更新 icache

    // 指令提交信息
    output  logic   [31:0]      end_pc,
    output  logic   [31:0]      end_inst,
    output  logic   [31:0]      end_addr,

    // pmc 相关信号
    output  logic               pmc_memery_ok,

    // 全局流水线控制信号
    output  logic               err_refresh,
    output  logic               err_intr,       // 标志此次异常为外部中断触发
    output  logic               err_except,     // 标志此次异常为错误处理
    output  logic   [3:0]       err_code,
    output  logic               err_ret,
    output  logic               icache_fence
);

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    reg                 m_working;          // 是否正在因 exu 访存

    reg                 m_is_write;         // 当前是否为写事件
    reg     [1:0]       m_mask;
    reg     [31:0]      m_addr;
    reg     [31:0]      m_wdata;
    reg                 m_rsign;

    reg     [31:0]      m_end_pc;
    reg     [31:0]      m_end_inst;

    reg     [4:0]       m_gpr_a;

    logic               m_icache_work;
    logic               m_exu_handshake;
    logic               m_struct_hazard;    // 是否发生结构冒险

    // 在 arbiter 模块，work 是访存任务执行标志
    logic               m_work_end;         // 访存完成
    logic               m_work_start;

    logic               m_wb_en;            // exu 握手立即写回
    logic   [31:0]      m_wb_pc;            // 正在写回的指令的地址
    logic   [31:0]      m_wb_inst;          // 正在写回的指令的内容
    logic   [31:0]      m_wb_addr;

    logic               m_error;            // 发生异常或中断
    logic   [3:0]       m_err_code;         // 异常编号

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    // 成立条件：arbiter 未工作，未发生结构冒险
    assign ae_ready     =   !m_working && !m_struct_hazard;

    assign ae_wb_en     =   ag_wen;
    assign ae_wb_gpr    =   ag_waddr;

    assign pmc_memery_ok = m_work_end;


    // lsu read
    always_comb begin
        al_rvalid      =   m_icache_work ? iha_rvalid :
                           m_is_write ? 1'b0 : m_working;
        al_raddr       =   m_icache_work ? iha_raddr : m_addr;
        al_rlen        =   m_icache_work ? iha_rlen : '0;
        al_rburst      =   m_icache_work ? iha_rburst : 1'b0;
        al_rmask       =   m_icache_work ? iha_rmask : m_mask;
        al_rsign       =   m_icache_work ? 1'b0 : m_rsign;

        aih_rready   =   m_icache_work ? la_rready : '0;
        aih_rdata    =   m_icache_work ? la_rdata : '0;
        aih_rerr     =   m_icache_work ? la_rerr : '0;
    end


    // lsu write
    always_comb begin
        al_wvalid  =   m_is_write && !m_icache_work ? m_working : '0;
        al_wdata   =   m_is_write && !m_icache_work ? m_wdata : '0;
        al_waddr   =   m_is_write && !m_icache_work ? m_addr : '0;
        al_wburst  =   '0;
        al_wlen    =   '0;
        al_wmask   =   m_is_write && !m_icache_work ? m_mask : '0;
    end


    // csr 写回
    always_comb begin
        ac_waddr       =   ea_csr_a;
        ac_wdata       =   ea_csr_d;
        ac_wen         =   m_wb_en && ea_csr_e;
    end


    // 异常处理
    always_comb begin
        end_pc      =   m_wb_pc;
        end_inst    =   m_wb_inst;
        end_addr    =   m_wb_addr;

        // 多种触发源，预测错误的跳转 ，fencei ，中断 ，cpu异常
        icache_fence =  m_wb_en && ea_fencei;
        err_refresh =   m_error || (m_wb_en && (ea_jmp_en || ea_fencei || ea_intr || ea_err_ret));
        err_except  =   m_error;
        err_intr    =   m_wb_en && ea_intr;
        err_code    =   m_error ? m_err_code : ea_intr ? ea_err_code : '0;
        err_ret     =   m_wb_en && ea_err_ret;
    end


    // ifu 更新信号驱动
    always_comb begin
        af_jmp     =   m_wb_en && ea_jmp_en;
        af_jmp_pc  =   m_wb_en ? ea_jmp_pc : '0;
    end


    // gpr 写回
    always_comb begin
        ag_wdata    =   (m_working && !m_is_write) ? la_rdata : ea_gpr_d;
        ag_waddr    =   m_working ? m_gpr_a : ea_gpr_a;
        ag_wen      =   !m_error && m_working ?
                        (m_work_end && !m_is_write) :
                        (ea_gpr_e && m_wb_en);
    end

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    always_comb begin
        m_icache_work   = !m_working && iha_rvalid;
        m_struct_hazard = iha_rvalid && (ea_mem_e || ea_fencei);

        m_exu_handshake = ea_valid && ae_ready;

        m_work_start    = m_exu_handshake && ea_mem_e && !iha_rvalid;
        m_work_end      = m_working && (m_is_write ? la_wfinish : la_rready);

        m_wb_en         = m_exu_handshake && !ea_mem_e;
        m_wb_pc         = m_working ? m_end_pc : ea_err_pc;        // m_working 判断是否为访存写回
        m_wb_inst       = m_working ? m_end_inst : ea_err_inst;    // 同上
        m_wb_addr       = m_working ? m_addr : ea_mem_a;           // 同上

        m_error         = m_working ? (m_work_end && (m_is_write ? la_werr : la_rerr))
                                    : (m_exu_handshake && ea_err_en);
        m_err_code      = m_working ? m_is_write ? 4'd7 : 4'd5 : ea_err_code;
    end

//-----------------------------------------------------------------
// State Machiness
//-----------------------------------------------------------------

    // 工作状态控制，数据持久化
    always_ff @(posedge clock) begin
        if (reset) begin
            m_working <= '0;
            m_is_write <= '0;
            m_mask <= '0;
            m_addr <= '0;
            m_wdata <= '0;
            m_rsign <= '0;
        end
        else if (m_work_start) begin
            m_working <= 1'b1;
            m_is_write <= ea_mem_w;
            m_mask <= ea_mem_m;
            m_addr <= ea_mem_a;
            m_wdata <= ea_mem_d;
            m_rsign <= ea_mem_s;
            m_gpr_a <= ea_gpr_a;
        end
        else if (m_work_end) begin
            m_working <= 1'b0;
        end
    end


    // 指令信息保存
    always_ff @(posedge clock) begin
        if (reset) begin
            m_end_pc <= '0;
            m_end_inst <= '0;
        end
        else if (m_exu_handshake && !ea_intr) begin
            m_end_inst <= ea_err_inst;
            m_end_pc <= ea_err_pc;
        end
    end

endmodule
