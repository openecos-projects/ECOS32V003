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

    // ifu 取指信号
    input   logic               fa_valid,
    output  logic               af_ready,
    input   logic   [31:0]      fa_addr,
    output  logic   [31:0]      af_inst,
    output  logic               af_err,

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
    input   logic   [2:0]       ea_amo_opt,    // amo 操作
    input   logic   [31:0]      ea_amo_addr,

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

    // 跳转或 fencei 后的取指地址
    output  logic   [31:0]      af_jmp_pc,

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
    output  logic               err_ret
);

//-----------------------------------------------------------------
// Local Params
//-----------------------------------------------------------------

    typedef enum logic [1:0] {
        IFU_IDLE,
        IFU_READ,
        IFU_DROP        // 流水线已刷新，等待丢弃本次取指结果
    } ifu_stat_t;


    // exu 访存状态
    typedef enum logic [1:0] {
        ABT_IDLE,
        ABT_READ,
        ABT_AMO,        // 保持访存地址，计算待写入的数据
        ABT_WRITE
    } abt_stat_t;

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    ifu_stat_t          m_ifu_stat;
    logic               m_ifu_start;
    logic               m_ifu_work;

    abt_stat_t          m_stat;
    logic               m_working /* verilator public_flat_rd */; // score 判断访存是否完成

    reg     [1:0]       m_mask;
    logic   [1:0]       m_lsu_mask;
    reg     [31:0]      m_addr;
    reg     [31:0]      m_wdata;
    reg                 m_rsign;
    logic   [31:0]      m_in_addr;

    // 原子操作
    logic               m_amo_ea_en;        // exu 发来原子操作
    logic               m_amo_sc;
    logic               m_amo_sc_fail;
    reg                 m_amo_rsv_f;        // lr.w 保留地址有效
    reg     [29:0]      m_amo_rsv;          // 以字为单位保留
    logic               m_amo_hit;

    reg     [2:0]       m_amo_opt;
    logic               m_amo_en;           // 当前访存为原子操作
    logic               m_amo_rw;           // 需要读后再写
    reg     [31:0]      m_amo_rdata;
    logic   [31:0]      m_amo_res;

    // 加法器信号
    logic               m_adder_sub;
    logic   [31:0]      m_adder_res;
    logic               m_adder_carry;
    logic               m_adder_over;
    logic   [31:0]      m_adder_arg1;
    logic   [31:0]      m_adder_arg2;
    logic               m_adder_less;

    reg     [31:0]      m_end_pc;
    reg     [31:0]      m_end_inst;

    reg     [4:0]       m_gpr_a;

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
        al_rvalid  =   m_stat == ABT_READ || m_ifu_start || m_ifu_work;
        al_raddr   =   m_working || m_ifu_work ? m_addr : fa_addr;
        al_rlen    =   '0;
        al_rburst  =   '0;
        al_rmask   =   m_working ? m_lsu_mask : 2'b10;
        al_rsign   =   m_working && m_rsign;
    end


    // lsu write
    always_comb begin
        al_wvalid  =   m_stat == ABT_WRITE;
        al_wdata   =   m_wdata;
        al_waddr   =   m_addr;
        al_wburst  =   '0;
        al_wlen    =   '0;
        al_wmask   =   m_lsu_mask;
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
        err_refresh =   m_error || (m_wb_en && (ea_jmp_en || ea_fencei || ea_intr || ea_err_ret));
        err_except  =   m_error;
        err_intr    =   m_wb_en && ea_intr;
        err_code    =   m_error ? m_err_code : ea_intr ? ea_err_code : '0;
        err_ret     =   m_wb_en && ea_err_ret;
    end


    // ifu 取指与跳转
    always_comb begin
        af_ready   =   la_rready && (m_ifu_start || m_ifu_stat == IFU_READ) && !err_refresh;
        af_inst    =   la_rdata;
        af_err     =   la_rerr;
        af_jmp_pc  =   ea_fencei ? ea_err_pc + 32'd4 : ea_jmp_pc;
    end


    // gpr 写回
    always_comb begin
        ag_waddr    =   m_working ? m_gpr_a : ea_gpr_a;
        ag_wen      =   m_working ? m_work_end && !m_error && (m_stat == ABT_READ || m_amo_en) :
                        ea_gpr_e && m_wb_en;

        // sc.w 成功写回 0，失败直接写回 1。读改写指令返回修改前的数据
        case (m_stat)
            ABT_READ  : ag_wdata = la_rdata;
            ABT_WRITE : ag_wdata = m_amo_rw ? m_amo_rdata : '0;
            default   : ag_wdata = m_amo_sc_fail ? 32'd1 : ea_gpr_d;
        endcase
    end

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    // 已经发出的取指需等待读完成
    always_comb begin
        m_working       = m_stat != ABT_IDLE;
        m_ifu_work      = m_ifu_stat != IFU_IDLE;
        m_struct_hazard = m_ifu_work && ea_mem_e;
    end


    // 同时请求时优先处理 exu 访存
    always_comb begin
        m_ifu_start     = fa_valid && !m_ifu_work && !m_working && !m_work_start;
    end


    // 原子操作直接使用 rs1，普通访存使用 alu 计算的地址
    always_comb begin
        m_amo_ea_en     = |ea_amo_opt;
        m_in_addr       = m_amo_ea_en ? ea_amo_addr : ea_mem_a;
        m_amo_hit       = m_amo_rsv_f && (m_amo_rsv == m_in_addr[31:2]);
        m_amo_sc        = m_amo_ea_en && ea_mem_m == 2'b11;
        m_amo_sc_fail   = m_amo_sc && !m_amo_hit;

        m_amo_en        = |m_amo_opt;
        m_amo_rw        = m_amo_en && m_mask == 2'b01;
        m_lsu_mask      = m_amo_en ? 2'b10 : m_mask;
    end


    // 加法器逻辑
    always_comb begin
        m_adder_arg1 = m_stat == ABT_AMO ? m_amo_rdata : '0;
        m_adder_arg2 = m_stat == ABT_AMO ? m_wdata : '0;
        m_adder_sub  = m_amo_opt[2:1] == 2'b11;
        m_adder_less = m_rsign ? (m_adder_res[31] ^ m_adder_over) : !m_adder_carry;
    end


    // amo 计算，rs2 的值保存在 m_wdata 中
    always_comb begin
        case (m_amo_opt)
            3'b001 : m_amo_res = m_wdata;
            3'b010 : m_amo_res = m_adder_res;
            3'b011 : m_amo_res = m_wdata ^ m_amo_rdata;
            3'b100 : m_amo_res = m_wdata & m_amo_rdata;
            3'b101 : m_amo_res = m_wdata | m_amo_rdata;
            3'b110 : m_amo_res = m_adder_less ? m_amo_rdata : m_wdata;
            3'b111 : m_amo_res = m_adder_less ? m_wdata : m_amo_rdata;
            default: m_amo_res = '0;
        endcase
    end


    always_comb begin
        m_exu_handshake = ea_valid && ae_ready;

        m_work_start    = m_exu_handshake && ea_mem_e;
        m_work_end      = (m_stat == ABT_READ && la_rready && (!m_amo_rw || la_rerr)) ||
                          (m_stat == ABT_WRITE && la_wfinish);

        m_wb_en         = m_exu_handshake && (!ea_mem_e || m_amo_sc_fail);
        m_wb_pc         = m_working ? m_end_pc : ea_err_pc;        // m_working 判断是否为访存写回
        m_wb_inst       = m_working ? m_end_inst : ea_err_inst;    // 同上
        m_wb_addr       = m_working ? m_addr : m_in_addr;          // 同上

        // 读改写指令的读、写阶段均报告写访问异常
        m_error         = m_working ? (m_work_end && (m_stat == ABT_WRITE ? la_werr : la_rerr))
                                    : (m_exu_handshake && ea_err_en);
        m_err_code      = m_working ? (m_stat == ABT_WRITE || m_amo_rw ? 4'd7 : 4'd5) : ea_err_code;
    end

//-----------------------------------------------------------------
// State Machine
//-----------------------------------------------------------------

    // 刷新时不能撤销已发出的读请求，等旧数据返回后再取指
    always_ff @(posedge clock) begin
        if (reset || la_rready)
            m_ifu_stat <= IFU_IDLE;
        else if (m_ifu_start)
            m_ifu_stat <= IFU_READ;
        else if (m_ifu_work && err_refresh)
            m_ifu_stat <= IFU_DROP;
    end


    // 从读请求到写响应期间保持 LSU 占用，读失败时直接结束
    always_ff @(posedge clock) begin
        if (reset)
            m_stat <= ABT_IDLE;
        else begin
            case (m_stat)
                ABT_IDLE : begin
                    if (m_work_start && !m_amo_sc_fail)
                        m_stat <= ea_mem_w || m_amo_sc ? ABT_WRITE : ABT_READ;
                end

                ABT_READ : begin
                    if (la_rready)
                        m_stat <= m_amo_rw && !la_rerr ? ABT_AMO : ABT_IDLE;
                end

                ABT_AMO : m_stat <= ABT_WRITE;

                ABT_WRITE : begin
                    if (la_wfinish) m_stat <= ABT_IDLE;
                end

                default: m_stat <= ABT_IDLE;
            endcase
        end
    end


    // 取指与访存共用地址寄存器
    always_ff @(posedge clock) begin
        if (reset) begin
            m_amo_opt <= '0;
            m_mask <= '0;
            m_addr <= '0;
            m_wdata <= '0;
            m_rsign <= '0;
        end
        else if (m_work_start) begin
            m_amo_opt <= ea_amo_opt;
            m_mask <= ea_mem_m;
            m_addr <= m_in_addr;
            m_wdata <= ea_mem_d;
            m_rsign <= ea_mem_s;
            m_gpr_a <= ea_gpr_a;
        end
        else if (m_stat == ABT_READ && la_rready && m_amo_rw)
            m_amo_rdata <= la_rdata;
        else if (m_stat == ABT_AMO)
            m_wdata <= m_amo_res;
        else if (m_ifu_start) begin
            m_addr <= fa_addr;
        end
    end


    // lr.w 成功后建立保留，sc.w 无论成功与否均清除保留
    // 这里只能检测本核的写入，DMA 写入不会清除保留
    always_ff @(posedge clock) begin
        if (reset)
            m_amo_rsv_f <= 1'b0;
        else if (m_work_start && (m_amo_ea_en || (ea_mem_w && m_amo_hit)))
            m_amo_rsv_f <= 1'b0;
        else if (m_stat == ABT_READ && la_rready && !la_rerr && m_amo_en && !m_amo_rw) begin
            m_amo_rsv <= m_addr[31:2];
            m_amo_rsv_f <= 1'b1;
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

//-----------------------------------------------------------------
// Instantiation
//-----------------------------------------------------------------

    darch_adder #(
        .ND_OVER(1),
        .ARG_WIDTH(32)
     ) amo_adder (
        .sub  (m_adder_sub),
        .arg1 (m_adder_arg1),
        .arg2 (m_adder_arg2),
        .carry(m_adder_carry),
        .over (m_adder_over),
        .res  (m_adder_res)
    );

endmodule
