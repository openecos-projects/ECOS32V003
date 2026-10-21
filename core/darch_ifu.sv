`define RESET_PC    32'h20000000

module darch_ifu
(
    input   logic               clock,
    input   logic               reset,

    // 取指请求 icache 交互
    output  logic               fih_valid,
    input   logic               ihf_ready,
    output  logic   [31:0]      fih_addr,
    input   logic   [31:0]      ihf_inst,
    input   logic               ihf_err,        // 取指异常，当 ifu 握手时有效

    // idu 交互
    output  logic               fd_valid,
    input   logic               df_ready,
    output  logic   [31:0]      fd_inst,
    output  logic   [31:0]      fd_pc,
    output  logic               fd_inst_err,   // 指示该指令取指/地址异常
    output  logic   [3:0]       fd_inst_ecode, // 指示错误码 err code

    // 跳转/异常/中断/fencei 都会使 err_refresh 置高
    input   logic               err_refresh,    // 刷新使能

    // 跳转
    input   logic               af_jmp,
    input   logic   [31:0]      af_jmp_pc,

    // 异常/中断
    input   logic               err_except,
    input   logic               err_intr,
    input   logic   [31:0]      cf_tvec,        // 异常处理地址

    input   logic               err_ret,        // 异常处理返回
    input   logic   [31:0]      cf_epc,

    //  fencei
    input   logic   [31:0]      end_pc,         // 当 fencei 触发时，更新 pc + 4
    input   logic               icache_fence
);

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    // 握手控制
    reg                 m_font;
    reg                 m_back;
    logic               m_xor_ctrl; // font xor back
    logic               m_ich_handshake;
    logic               m_idu_handshake;

    reg     [31:0]      m_if_pc;        // 当前取指 pc
    logic   [31:0]      m_next_pc;      // if pc + 4

    reg     [31:0]      m_inst;

    // ifu 识别到异常，标志停止工作
    logic               m_stop;

    // pc 指令地址未对齐
    logic               m_if_misaligned;
    reg     [3:0]       m_if_ecode;
    reg                 m_if_err;

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    // icache 交互
    always_comb begin
        fih_valid   =   (m_xor_ctrl || m_idu_handshake) && !m_stop;
        fih_addr    =   m_idu_handshake ? m_next_pc : m_if_pc;
    end


    // idu 交互
    always_comb begin
        fd_valid       =   !m_xor_ctrl;
        fd_inst        =   m_inst;
        fd_pc          =   m_if_pc;
        fd_inst_err    =   m_if_err;
        fd_inst_ecode  =   m_if_ecode;
    end

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    always_comb begin
        m_if_misaligned =   m_if_pc[1:0] != 2'b0;
        m_stop          =   m_if_err || m_if_misaligned;
        m_next_pc       =   m_if_pc + 32'd4;

        m_idu_handshake =   fd_valid && df_ready;
        m_ich_handshake =   fih_valid && ihf_ready;

        m_xor_ctrl      =   m_font ^ m_back;
    end

//-----------------------------------------------------------------
// State Machine
//-----------------------------------------------------------------

    // 指令传递
    always_ff @(posedge clock) begin
        if (reset) begin
            m_if_err <= 1'b0;
        end
        else if (err_refresh) begin
            m_if_err <= 1'b0;
        end
        else if (m_xor_ctrl && m_if_misaligned) begin
            // 地址未对齐错误处理
            m_inst <= '0;
            m_if_err <= 1'b1;
            m_if_ecode <= 4'd0;
        end
        else if (m_ich_handshake) begin
            // 取指完成
            m_inst <= ihf_inst;
            // 取指错误处理
            m_if_err <= ihf_err;
            m_if_ecode <= 4'd1;
        end
    end


    // pc 更新
    always_ff @(posedge clock) begin
        if (reset)
            m_if_pc <= `RESET_PC;
        else if (err_refresh) begin
            // 流水线刷新处理
            m_if_pc <= err_intr || err_except ? cf_tvec :
                       err_ret ? cf_epc :
                       af_jmp ? af_jmp_pc :
                       icache_fence ? end_pc + 32'd4 : `RESET_PC;
        end
        else if (m_idu_handshake)
            m_if_pc <= m_next_pc;
    end


    // font back 流控
    always_ff @(posedge clock) begin
        if (reset || err_refresh)
            m_font <= 1'b1;
        else if (m_xor_ctrl && m_if_misaligned)
            m_font <= ~m_font;
        else if (m_ich_handshake)
            m_font <= ~m_font;

        if (reset || err_refresh)
            m_back <= 1'b0;
        else if (m_idu_handshake)
            m_back <= ~m_back;
    end

endmodule
