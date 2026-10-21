module darch_alu 
(
    input   logic               en,
    input   logic   [3:0]       opt,
    input   logic   [31:0]      arg1,
    input   logic   [31:0]      arg2,
    input   logic               sign,

    output  logic   [31:0]      res     // alu result
);

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    logic   [31:0]      m_ret;

    // 加法器信号
    logic               m_adder_sub;    // 是否变为减法
    logic   [31:0]      m_adder_arg;
    logic   [31:0]      m_adder_res;
    logic               m_adder_carry;
    logic               m_adder_over;
    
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

    assign res  = en ? m_ret : '0;

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    // 加法器逻辑
    always_comb begin
        // 减法等于加法操作数取反 + 1
        m_adder_sub = opt == 4'b1000 || opt[2:0] == 3'b110;
        m_adder_arg = m_adder_sub ? ~arg2 : arg2;

        // 无符号数进位
        {m_adder_carry, m_adder_res} = arg1 + m_adder_arg + 32'(m_adder_sub);
        
        // 有符号溢出：两个操作数符号相同，结果符号不同
        m_adder_over = (~(arg1[31] ^ m_adder_arg[31])) && (arg1[31] ^ m_adder_res[31]); 
    end

    
    // 运算/位移 结果
    always_comb begin
        m_less  = sign ? (m_adder_res[31] ^ m_adder_over) : !m_adder_carry;
        m_equal = arg1 == arg2;

        m_shamt = arg2[4:0];
        m_sll   = arg1 << m_shamt;
        m_srl   = arg1 >> m_shamt;
        m_sra   = $unsigned($signed(arg1) >>> m_shamt);

        m_xor   = arg1 ^ arg2;
        m_and   = arg1 & (opt[3] ? ~arg2 : arg2);
        m_or    = arg1 | arg2;
    end


    // 输出结果
    always_comb begin
        m_ret = '0;

        case (opt[2:0])
            3'b000 : m_ret = m_adder_res;
            3'b001 : m_ret = m_and;
            3'b010 : m_ret = m_or;
            3'b011 : m_ret = m_xor;
            3'b100 : m_ret = m_sll;
            3'b101 : m_ret = opt[3] ? m_sra : m_srl;
            3'b110 : m_ret = opt[3] ? 32'(!m_less) : 32'(m_less);
            3'b111 : m_ret = opt[3] ? 32'(!m_equal) : 32'(m_equal);
            default: m_ret = '0;
        endcase
    end

endmodule
