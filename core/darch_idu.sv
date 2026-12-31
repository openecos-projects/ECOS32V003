// idu 解码后数据包定义
// gpr_rs1 [4:0]                gpr_wen [0:0]
// gpr_rs2 [4:0]                gpr_ren [1:0]
// exu_rd [4:0]
// exu_imm [31:0]
//
// alu_args [2:0] :             pc_opt [0:0] :
//      000 rs1, rs2                0 exception
//      001 rs1, imm                  && exu_jump && !decode.alu_en => mret
//      010 pc , imm                  && exu_jump => branch
//      100 csr, rs1                1 pc + 4
//      101 csr, imm
//                              exu_jump [0:0] 交换提供给 abt 的 pc <==> rd
//
// alu_opt [3:0] :              alu_en [0:0] 是否启用 alu
//      0000 add                alu_mdu [0:0] 是否为 mdu 计算
//      1000 sub
//      0001 and                csr_wen [0:0]
//      1001 andn               csr_ren [0:0]
//      0010 or
//      0011 xor                csr_raddr [11:0]
//      0100 lshift             csr_waddr [11:0]
//      0101 rshift logic
//      1101 rshift math
//      0110 compare (< )
//      1110 compare (>=)
//      0111 equal
//      1111 not equal
//
// MUL/DIV 复用 alu_opt，直接以 funct3 作为 opt 的值
//
// sign [0:0] : 是否为有符号操作
// fencei [0:0] : fencei
//
// mem_opt [1:0] :              mem_type [0:0] : load or store
//      00 b                    mem_en [0:0]
//      01 h | amo
//      10 w | lr.w
//      11 d | sc.w
//
// mem_amo != 0 && mem_opt == 10/11 :: lr.w/sc.w
//
// mem_amo [2:0] 原子操作
//      000 普通访存
//      001 swap
//      010 add
//      011 xor
//      100 and
//      101 or
//      110 min
//      111 max
//      其他关键信息直接复用访存信号，但是不置高 alu_en


import darch_decode_pkg::*;


module darch_idu
(
    input   logic               clock,
    input   logic               reset,

    // ifu 交互
    input   logic               fd_valid,
    output  logic               df_ready,
    input   logic   [31:0]      fd_inst,
    input   logic   [31:0]      fd_pc,
    input   logic               fd_inst_err,   // 指示该指令取指/地址异常
    input   logic   [3:0]       fd_inst_ecode, // 指示错误码 err code

    // exu 交互
    output  logic               de_valid,
    input   logic               ed_ready,
    output  decode_t            de_decode,

    // gpr 读端口
    output  logic   [1:0]       dg_ren,
    output  logic   [4:0]       dg_rs1_addr,
    output  logic   [4:0]       dg_rs2_addr,

    // csr 读端口
    output  logic               dc_ren,
    output  logic   [11:0]      dc_raddr,

    // 异常刷新
    input   logic               err_refresh
);

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    // 握手控制
    reg                 m_font;
    reg                 m_back;
    logic               m_xor_ctrl; // font xor back
    logic               m_ifu_handshake;
    logic               m_exu_handshake;

    // 数据保持
    reg     [31:0]      m_inst;
    reg     [31:0]      m_decode_pc;
    reg                 m_inst_err;
    reg     [3:0]       m_inst_ecode;

    // 解码用参数
    idu_opcode_t        m_opcode;

    decode_t            m_decode;

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    always_comb begin
        df_ready = !m_xor_ctrl || m_exu_handshake;

        de_valid = m_xor_ctrl; // 单周期解码，开始解码=解码完成

        de_decode = m_decode;

        dg_ren = m_decode.gpr_ren;
        dg_rs1_addr = m_decode.gpr_rs1;
        dg_rs2_addr = m_decode.gpr_rs2;

        dc_ren = m_decode.csr_ren;
        dc_raddr = m_decode.csr_raddr;
    end

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    // 解码参数赋值
    always_comb begin
        m_opcode = idu_opcode_t'(m_inst[6:0]);

        m_ifu_handshake = fd_valid && df_ready;
        m_exu_handshake = de_valid && ed_ready;

        m_xor_ctrl = m_font ^ m_back;
    end


    always_comb begin
        m_decode = '0;

        if (m_inst_err) begin
            m_decode.err = 1'b1;
            m_decode.err_code = m_inst_ecode;
        end
        else begin
            case (m_opcode)
                IDU_OPIMM : m_decode = decode_opimm(m_inst);

                IDU_OP : m_decode = decode_op(m_inst);

                IDU_AUIPC : m_decode = decode_auipc_lui(m_inst);

                IDU_LUI : m_decode = decode_auipc_lui(m_inst);

                IDU_JALR : m_decode = decode_jalr(m_inst);

                IDU_JAL : m_decode = decode_jal(m_inst);

                IDU_LOAD : m_decode = decode_load(m_inst);

                IDU_STORE : m_decode = decode_store(m_inst);

                IDU_BRANCH : m_decode = decode_branch(m_inst);

                IDU_SYSTEM : m_decode = decode_system(m_inst);

                IDU_MISCMEM : m_decode = decode_miscmem(m_inst);

                IDU_AMO : m_decode = decode_amo(m_inst);

                default: begin
                    m_decode.err = 1'b1;
                    m_decode.err_code = 4'd2;
                end
            endcase
        end

        m_decode.pc = m_decode_pc;
        m_decode.inst = m_inst;
    end

//-----------------------------------------------------------------
// State Machine
//-----------------------------------------------------------------

    // font back 流控
    always_ff @(posedge clock) begin
        if (reset || err_refresh)
            m_font <= 1'b0;
        else if (m_ifu_handshake)
            m_font <= ~m_font;

        if (reset || err_refresh)
            m_back <= 1'b0;
        else if (m_exu_handshake)
            m_back <= ~m_back;
    end


    // 数据锁存
    always_ff @(posedge clock) begin
        if (reset || err_refresh) begin
            m_inst_err <= '0;
            m_inst_ecode <= '0;
        end
        else if (m_ifu_handshake) begin
            m_inst <= fd_inst;
            m_decode_pc <= fd_pc;
            m_inst_err <= fd_inst_err;
            m_inst_ecode <= fd_inst_ecode;
        end
    end

endmodule
