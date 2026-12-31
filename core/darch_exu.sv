import darch_decode_pkg::decode_t;

module darch_exu
(
    input   logic               clock,
    input   logic               reset,

    // idu 交互
    input   logic               de_valid,
    output  logic               ed_ready,
    input   decode_t            de_decode,

    // gpr 数据
    input   logic   [31:0]      ge_rs1_data,
    input   logic   [31:0]      ge_rs2_data,

    // csr 数据
    input   logic   [31:0]      ce_rdata,

    // csr 中断使能
    input   logic               ce_intr_en,
    input   logic   [3:0]       ce_intr_code,

    // arbiter 交互
    output  logic               ea_valid,
    input   logic               ae_ready,

    // arbiter 完成写回通知
    input   logic               ae_wb_en,
    input   logic   [4:0]       ae_wb_gpr,

    // ----------------  arbiter 交互信号 ----------------
    // 以下为 [xxx_xxx_x] 后缀说明
    // e:enable  a:address  d:data  w:write  m:mask  s:sign
    // 使能      地址       数据    写否     掩码    符号

    // exu gpr 写回信息
    output  logic               ea_gpr_e,      // 当指令已识别异常，exu 不会置高
    output  logic   [4:0]       ea_gpr_a,
    output  logic   [31:0]      ea_gpr_d,

    // exu csr 写回信息
    output  logic               ea_csr_e,      // 当指令已识别异常，exu 不会置高
    output  logic   [11:0]      ea_csr_a,
    output  logic   [31:0]      ea_csr_d,

    // exu 内存操作信息
    output  logic               ea_mem_e,      // 当指令已识别异常，exu 不会置高
    output  logic               ea_mem_w,
    output  logic   [1:0]       ea_mem_m,
    output  logic               ea_mem_s,
    output  logic   [31:0]      ea_mem_a,      // 非访存指令时应为 '0
    output  logic   [31:0]      ea_mem_d,
    output  logic   [2:0]       ea_amo_opt,    // amo 操作
    output  logic   [31:0]      ea_amo_addr,

    // 指令上下文信息
    output  logic   [31:0]      ea_err_pc,     // 指令地址 PC，未发生异常时任然提供
    output  logic   [31:0]      ea_err_inst,   // 指令，未发生异常时任然提供
    output  logic   [3:0]       ea_err_code,   // 错误编号
    output  logic               ea_err_en,     // 错误使能
    output  logic               ea_err_ret,    // 陷阱返回

    // 跳转指令信号
    output  logic   [31:0]      ea_jmp_pc,     // 跳转 pc
    output  logic               ea_jmp_en,     // 跳转使能

    // fence 指令
    output  logic               ea_fencei,

    // 识别到有效的中断
    output  logic               ea_intr,       // exu 打包的中断信号

    // ---------------------------------------------

    input   logic               err_refresh     // 异常刷新
);

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    // alu 参数
    reg                 m_alu_valid;
    reg                 m_alu_mdu;
    reg     [3:0]       m_alu_opt;
    reg     [31:0]      m_alu_arg1;
    reg     [31:0]      m_alu_arg2;
    logic   [31:0]      m_alu_res;
    logic   [31:0]      m_alu_out;
    logic               m_alu_ready;
    logic               m_alu_handshake;

    // gpr 参数
    reg                 m_gpr_wen;
    reg     [4:0]       m_gpr_rd_a;

    // csr 参数
    reg                 m_csr_ren;
    reg                 m_csr_wen;
    reg     [11:0]      m_csr_waddr;
    reg     [31:0]      m_csr_rdata;

    // 指示 jal jalr branch，通过 pc opt 区分 jal? branch
    reg                 m_jump;
    logic               m_branch;           // 分支是否跳转
    reg     [31:0]      m_imm;
    reg                 m_pc_opt;

    // 访存参数
    reg                 m_mem_e;
    reg                 m_mem_w;
    reg     [1:0]       m_mem_m;
    reg     [31:0]      m_mem_d;
    reg     [2:0]       m_amo_opt;
    reg     [31:0]      m_amo_addr;
    logic               m_is_amo;

    // 地址未对齐异常
    logic               m_mem_misaligned;
    logic   [1:0]       m_mem_mask;         // 地址掩码
    logic   [1:0]       m_mem_laddr;        // 低两位地址和
    logic   [3:0]       m_mem_ecode;

    // 通用控制参数
    reg                 m_sign;
    reg                 m_fencei;

    // 访存写回前，阻止后续指令读写同一目的寄存器
    logic               m_raw_lock;
    logic               m_raw_unlock;
    logic               m_raw_rs1;
    logic               m_raw_rs2;
    logic               m_waw_rd;
    reg     [4:0]       m_raw_addr;
    logic   [4:0]       m_raw_gpr;

    // 错误信息
    reg                 m_err;
    reg     [3:0]       m_err_code;

    // 指令信息保持
    reg     [31:0]      m_pc;
    reg     [31:0]      m_inst;

    // 握手控制
    reg                 m_font;
    reg                 m_back;
    logic               m_xor_ctl;

    // 控制信号
    logic               m_idu_handshake;
    logic               m_abt_handshake;
    logic               m_csr_en;

    // 独立加法器
    logic   [31:0]      m_adder_arg;
    logic   [31:0]      m_adder;

    logic               m_reset;

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    always_comb begin
        // 当识别到有效指令后，若有 alu 操作则等待 alu ready
        // 若无 alu 操作，则默认下一周期完成
        ed_ready = (!m_xor_ctl || m_abt_handshake) && !m_raw_lock;
        ea_valid = m_xor_ctl && (!m_alu_valid || m_alu_ready);
    end


    // 写回信号
    always_comb begin
        ea_gpr_a = m_gpr_rd_a;
        ea_gpr_d = m_csr_en ? m_csr_rdata :
                    m_jump ? m_adder : m_alu_res;
        ea_gpr_e = ce_intr_en || m_mem_misaligned ? 1'b0 : m_gpr_wen;

        ea_csr_a = m_csr_waddr;
        ea_csr_d = m_alu_res;
        ea_csr_e = ce_intr_en ? 1'b0 : m_csr_wen;
    end


    // 访存操作信号选择
    always_comb begin
        ea_mem_a    = m_alu_res;
        ea_mem_d    = m_mem_d;
        ea_mem_w    = m_mem_w;
        ea_mem_s    = m_sign;
        ea_mem_m    = m_mem_m;
        ea_mem_e    = ce_intr_en || m_mem_misaligned ? 1'b0 : m_mem_e;
        ea_amo_opt  = m_amo_opt;
        ea_amo_addr = m_amo_addr;
    end


    // 跳转信号
    always_comb begin
        ea_jmp_en = ce_intr_en ? 1'b0 :                 // 中断
                     m_pc_opt ? m_jump :                // jal jalr
                     m_alu_valid ? m_branch : 1'b0;     // 分支

        ea_jmp_pc = m_pc_opt ? m_alu_res & (~32'b1) :
                     m_alu_valid && m_branch ? m_adder : '0;
    end


    // 中断与异常信号
    always_comb begin
        ea_err_pc      = m_pc;
        ea_err_inst    = m_inst;

        // 优先处理中断，直接取消未提交的指令
        ea_err_en      = ce_intr_en ? 1'b0 : m_err || m_mem_misaligned;
        ea_err_code    = ce_intr_en ? ce_intr_code :            // 中断
                          m_err ? m_err_code :                  // 前模块异常
                          m_mem_misaligned ? m_mem_ecode : '0;  // 未对齐访存

        ea_err_ret     = !ce_intr_en && !m_pc_opt && !m_alu_valid && m_jump;

        ea_intr        = ce_intr_en;

        ea_fencei      = m_fencei;
    end

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    always_comb begin
        m_xor_ctl = m_font ^ m_back;
        m_reset = reset || err_refresh;

        m_alu_handshake = m_alu_valid && m_alu_ready;
        m_alu_res = m_alu_handshake ? m_alu_out : '0;

        // 不等式成立则跳转
        m_branch        = m_alu_res[0];

        m_idu_handshake = de_valid && ed_ready;
        m_abt_handshake = ea_valid && ae_ready;

        m_csr_en        = m_csr_wen || m_csr_ren;

        m_adder_arg     = !m_pc_opt && m_alu_valid ? m_imm : 32'd4;
        m_adder         = m_pc + m_adder_arg;

        // raw 锁
        m_raw_unlock    = ae_wb_en && (ae_wb_gpr == m_raw_addr);
        m_raw_gpr       = m_raw_unlock ? '0 : m_raw_addr;
        m_raw_rs1       = de_decode.gpr_ren[0] && (m_raw_gpr == de_decode.gpr_rs1);
        m_raw_rs2       = de_decode.gpr_ren[1] && (m_raw_gpr == de_decode.gpr_rs2);
        m_waw_rd        = de_decode.gpr_wen && (m_raw_gpr == de_decode.gpr_rd);
        m_raw_lock      = (m_raw_rs1 || m_raw_rs2 || m_waw_rd) && m_raw_gpr != '0;
   end


    // 访存地址对齐判断
    always_comb begin
        m_is_amo = m_amo_opt != '0 && m_mem_e;
        m_mem_misaligned = 1'b0;
        m_mem_mask = m_is_amo ? 2'b10 : m_mem_m;
        m_mem_laddr = m_is_amo ? m_amo_addr[1:0] : m_alu_arg1[1:0] + m_alu_arg2[1:0];

        // lr.w 按读异常处理，sc.w 和其他原子操作按写异常处理
        m_mem_ecode = m_mem_w || (m_is_amo && m_mem_m != 2'b10) ? 4'd6 : 4'd4;

        if (m_mem_e) begin
            case (m_mem_mask)
                2'b00 : ;
                2'b01 : m_mem_misaligned = m_mem_laddr[0];
                2'b10 : m_mem_misaligned = m_mem_laddr != 2'b0;
                2'b11 : ;
                default:;
            endcase
        end
    end

//-----------------------------------------------------------------
// State Machine
//-----------------------------------------------------------------

    // alu 数据缓存
    always_ff @(posedge clock) begin
        if (m_reset) begin
            m_alu_valid <= 1'b0;
        end
        else if (m_idu_handshake) begin
            m_alu_valid <= de_decode.alu_en;
            m_alu_opt <= de_decode.alu_opt;
            m_imm <= de_decode.imm;
            m_alu_mdu <= de_decode.alu_mdu;

            // alu 参数分配
            case (de_decode.alu_args)
                3'b000 : begin m_alu_arg1 <= ge_rs1_data; m_alu_arg2 <= ge_rs2_data; end
                3'b001 : begin m_alu_arg1 <= ge_rs1_data; m_alu_arg2 <= de_decode.imm; end
                3'b010 : begin m_alu_arg1 <= de_decode.pc; m_alu_arg2 <= de_decode.imm; end
                3'b100 : begin m_alu_arg1 <= ce_rdata; m_alu_arg2 <= ge_rs1_data; end
                3'b101 : begin m_alu_arg1 <= ce_rdata; m_alu_arg2 <= de_decode.imm; end
                default: begin m_alu_arg1 <= '0; m_alu_arg2 <= '0; end
            endcase
        end
        else if (m_abt_handshake) m_alu_valid <= 1'b0;
    end


    // gpr/csr 数据缓存
    always_ff @(posedge clock) begin
        if (m_reset) begin
            m_csr_ren <= 1'b0;
            m_gpr_wen <= 1'b0;
            m_csr_wen <= 1'b0;
        end
        else if (m_idu_handshake) begin
            m_gpr_wen <= de_decode.gpr_wen;
            m_gpr_rd_a <= de_decode.gpr_rd;

            m_csr_wen <= de_decode.csr_wen;
            m_csr_waddr <= de_decode.csr_waddr;

            m_csr_ren <= de_decode.csr_ren;
            m_csr_rdata <= ce_rdata;
        end
        else if (m_abt_handshake) begin

            m_csr_ren <= 1'b0;
            m_gpr_wen <= 1'b0;
            m_csr_wen <= 1'b0;
        end
    end


    // 访存参数保持
    always_ff @(posedge clock) begin
        if (m_reset) begin
            m_mem_e <= 1'b0;
        end
        else if (m_idu_handshake) begin
            m_mem_e <= de_decode.mem_en;
            m_mem_m <= de_decode.mem_opt;
            m_mem_w <= de_decode.mem_type;
            m_mem_d <= ge_rs2_data;
            m_amo_opt <= de_decode.mem_amo;
            m_amo_addr <= ge_rs1_data;
        end
        else if (m_abt_handshake) begin
            m_mem_e <= 1'b0;
        end
    end


    // 其他数据缓存
    always_ff @(posedge clock) begin
        if (m_reset) begin
            m_sign <= 1'b0;
            m_jump <= 1'b0;
            m_pc_opt <= 1'b0;
            m_fencei <= 1'b0;
        end
        else if (m_idu_handshake) begin
            m_sign <= de_decode.sign;
            m_jump <= de_decode.jump;
            m_pc_opt <= de_decode.pc_opt;
            m_pc <= de_decode.pc;
            m_inst <= de_decode.inst;
            m_fencei <= de_decode.fencei;
        end
        else if (m_abt_handshake) begin
            m_sign <= 1'b0;
            m_jump <= 1'b0;
            m_pc_opt <= 1'b0;
            m_fencei <= 1'b0;
        end
    end


    // 错误信息保持
    always_ff @(posedge clock) begin
        if (m_reset) begin
            m_err <= 1'b0;
            m_err_code <= '0;
        end
        else if (m_idu_handshake) begin
            m_err <= de_decode.err;
            m_err_code <= de_decode.err_code;
        end
    end


    // raw 保护
    always_ff @(posedge clock) begin
        if (m_reset)
            m_raw_addr <= '0;
        else if (m_idu_handshake && de_decode.mem_en && !de_decode.mem_type)
            m_raw_addr <= de_decode.gpr_rd; // load 和原子指令触发
        else if (m_raw_unlock)
            m_raw_addr <= '0;
    end


    // font back 流控
    always_ff @(posedge clock) begin
        if (m_reset)
            m_font <= 1'b0;
        else if (m_idu_handshake)
            m_font <= ~m_font;

        if (m_reset)
            m_back <= 1'b0;
        else if (m_abt_handshake)
            m_back <= ~m_back;
    end

//-----------------------------------------------------------------
// Instantiation
//-----------------------------------------------------------------

    // darch 的 alu 代表着统一的计算单元
    // 逻辑算术，乘除法，甚至之后的浮点，都会实例化到其中
    // 感觉这样看着清爽一些
    darch_alu alu
    (
        .clock  (clock),
        .reset  (m_reset),
        .valid  (m_alu_valid),
        .finish (m_abt_handshake),
        .opt    (m_alu_opt),
        .arg1   (m_alu_arg1),
        .arg2   (m_alu_arg2),
        .sign   (m_sign),
        .mdu    (m_alu_mdu),
        .ready  (m_alu_ready),
        .res    (m_alu_out)
    );

endmodule
