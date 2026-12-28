module darch_alu
(
    input   logic               clock,
    input   logic               reset,

    input   logic               valid,
    input   logic               finish,
    input   logic   [3:0]       opt,
    input   logic   [31:0]      arg1,
    input   logic   [31:0]      arg2,
    input   logic               sign,
    input   logic               mdu,

    output  logic               ready,
    output  logic   [31:0]      res     // alu result
);

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    logic   [31:0]      m_alu_ret;

    logic   [31:0]      m_mul_ret;
    logic               m_mul_valid;
    logic               m_mul_ready;
    logic               m_mul_reset;

    logic   [31:0]      m_div_ret;
    logic               m_div_valid;
    logic               m_div_ready;
    logic               m_div_reset;

    // 加法器信号
    logic               m_adder_sub;    // 是否变为减法
    logic   [31:0]      m_adder_res;
    logic               m_adder_carry;
    logic               m_adder_over;
    logic   [31:0]      m_adder_arg1;
    logic   [31:0]      m_adder_arg2;
    
    // 比较运算信号
    logic               m_less;
    logic               m_equal;

    // 位移运算信号
    logic   [4:0]       m_shamt;
    logic   [31:0]      m_sll;  // 逻辑左移
    logic   [31:0]      m_srl;  // 逻辑右移
    logic   [31:0]      m_sra;  // 算数右移

    // 其他算数信号
    logic   [31:0]      m_xor;
    logic   [31:0]      m_and;
    logic   [31:0]      m_or;

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    assign res  = mdu ?  opt[2] ? m_div_ret : m_mul_ret : m_alu_ret;
    assign ready = mdu ? opt[2] ? m_div_ready : m_mul_ready : valid;

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    // 是否为减法操作
    assign m_adder_sub = opt == 4'b1000 || opt[2:0] == 3'b110;

    
    // 运算/位移 结果
    always_comb begin
        m_less  = sign ? (m_adder_res[31] ^ m_adder_over) : !m_adder_carry;
        m_equal = m_adder_arg1 == m_adder_arg2;

        m_shamt = m_adder_arg2[4:0];
        m_sll   = m_adder_arg1 << m_shamt;
        m_srl   = m_adder_arg1 >> m_shamt;
        m_sra   = $unsigned($signed(m_adder_arg1) >>> m_shamt);

        m_xor   = m_adder_arg1 ^ m_adder_arg2;
        m_and   = m_adder_arg1 & (opt[3] ? ~m_adder_arg2 : m_adder_arg2);
        m_or    = m_adder_arg1 | m_adder_arg2;
    end


    // 输出结果
    always_comb begin
        m_alu_ret = '0;

        case (opt[2:0])
            3'b000 : m_alu_ret = m_adder_res;
            3'b001 : m_alu_ret = m_and;
            3'b010 : m_alu_ret = m_or;
            3'b011 : m_alu_ret = m_xor;
            3'b100 : m_alu_ret = m_sll;
            3'b101 : m_alu_ret = opt[3] ? m_sra : m_srl;
            3'b110 : m_alu_ret = opt[3] ? 32'(!m_less) : 32'(m_less);
            3'b111 : m_alu_ret = opt[3] ? 32'(!m_equal) : 32'(m_equal);
            default: m_alu_ret = '0;
        endcase
    end


    always_comb begin
        m_adder_arg1 = valid && !mdu ? arg1 : '0;
        m_adder_arg2 = valid && !mdu ? arg2 : '0;

        m_mul_valid = valid && mdu && !opt[2];
        m_mul_reset = reset || finish;

        m_div_valid = valid && mdu && opt[2];
        m_div_reset = reset || finish;
    end

//-----------------------------------------------------------------
// Instantiation
//-----------------------------------------------------------------

    darch_adder #(
        .ND_OVER(1),
        .ARG_WIDTH(32)
     ) alu_adder (
        .sub  (m_adder_sub),
        .arg1 (m_adder_arg1),
        .arg2 (m_adder_arg2),
        .carry(m_adder_carry),
        .over (m_adder_over),
        .res  (m_adder_res)
    );


    // 乘法器
    darch_mul mul (
        .clock(clock),
        .reset(m_mul_reset),
        .valid(m_mul_valid),
        .ready(m_mul_ready),
        .arg1 (arg1),
        .arg2 (arg2),
        .opt  (opt[1:0]),
        .res  (m_mul_ret)
    );


    // 除法器
    darch_div div (
        .clock(clock),
        .reset(m_div_reset),
        .valid(m_div_valid),
        .ready(m_div_ready),
        .arg1 (arg1),
        .arg2 (arg2),
        .opt  (opt[1:0]),
        .res  (m_div_ret)
    );

endmodule
