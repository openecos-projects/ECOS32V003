// 基4 SRT 除法器
// 我只能说想出 SRT 算法的人太强了 QAQ
module darch_div
(
    input   logic           clock,
    input   logic           reset,

    input   logic           valid,
    output  logic           ready,

    input   logic   [31:0]  arg1,
    input   logic   [31:0]  arg2,
    input   logic   [1:0]   opt,

    output  logic   [31:0]  res
);

//-----------------------------------------------------------------
// Typedef
//-----------------------------------------------------------------

    // 除法法状态机
    typedef enum logic [1:0] {
        DIV_IDLE = 2'd0,
        DIV_WORK,
        DIV_DONE
    } div_stat_t;

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    // 输入参数
    logic   [31:0]      m_d_in;     // 除数
    logic   [31:0]      m_n_in;     // 被除数

    // q_next = q * 4 + q_digit
    // qm_next = q_next - 1
    reg     [31:0]      m_q, m_qm;  // q 为商，qm 为商减 1

    logic   [31:0]      m_d_abs;    // 保存除数绝对值，得出 qtab_d
    reg     [31:0]      m_d_shft;   // 初始规格化后的除数
    logic               m_d_one;    // 绝对值是 1

    logic   [31:0]      m_n_neg;    // 被除数相反数
    logic   [31:0]      m_n_abs;    // 保存被除数绝对值
    logic   [63:0]      m_n_shft;   // 初始规格化后的被除数
    reg     [32:0]      m_p;        // 部分余数，加上一位符号位
    reg     [31:0]      m_n_rest;   // 剩余被除数
    logic   [34:0]      m_y;        // 用于中间计算，得出 qtab_w
    logic   [34:0]      m_dq;       // y - q * d 中的 q * d

    // 加法器参数，对 部分余数计算 和 最后修正余数 进行服用
    logic   [34:0]      m_adder_arg1;
    logic   [34:0]      m_adder_arg2;
    logic   [34:0]      m_adder_res;
    logic               m_adder_sub;

    logic   [2:0]       m_qtab_d;   // 商表的除数高位输入
    logic signed [6:0]  m_qtab_w;   // 商表的部分余数高位输入

    logic   [2:0]       m_q_digit;  // 商数字，用于迭代商和部分余数

    logic   [4:0]       m_lzc_cnt;
    logic               m_lzc_zero;

    div_stat_t          m_stat;
    reg     [3:0]       m_cnt;      // srt 除法周期计数
    logic               m_is_neg;   // 最终结果是否为负数
    reg     [31:0]      m_q_mux;    // 最终商选择
    logic   [31:0]      m_res_q;    // 最终商
    logic   [31:0]      m_rem_mux;  // 余数选择
    logic   [31:0]      m_res_rem;  // 最终余数生成

    reg                 m_ready;

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    always_comb begin
        ready = m_ready;
        res = opt[1] ? m_res_rem : m_res_q;
    end

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    // 初始规格化
    always_comb begin
        m_n_in = valid ? arg1 : '0;
        m_d_in = valid ? arg2 : '0;

        m_n_neg = ~m_n_in + 32'd1;
        m_n_abs = !opt[0] & m_n_in[31] ? m_n_neg  : m_n_in;
        m_n_shft = {32'd0, m_n_abs} << m_lzc_cnt;

        m_d_abs = !opt[0] & m_d_in[31] ? ~m_d_in + 32'd1 : m_d_in;
        m_d_one = m_d_abs == 32'd1;
    end


    // SRT 除法计算
    always_comb begin
        // Y = 4 * P + rest
        m_y = {m_p[32:0], m_n_rest[31:30]};
        m_qtab_w = m_y[34:28];
        m_qtab_d = m_d_shft[30:28];

        // p_next = Y - dq
        m_dq = m_q_digit == 3'b0 ? '0 : {3'b0, m_d_shft} << m_q_digit[1];
    end


    // 加法器
    always_comb begin
        m_adder_sub = m_stat == DIV_WORK ? !m_q_digit[2] : 1'b0;
        m_adder_arg1 = m_stat == DIV_WORK ? m_y : {2'b0, m_p};
        m_adder_arg2 = m_stat == DIV_WORK ? m_dq : {3'b0, m_d_shft};

        m_adder_res = m_adder_arg1 + (m_adder_sub ? ~m_adder_arg2 : m_adder_arg2) + 35'(m_adder_sub);
    end


    // 结果计算
    always_comb begin
        // 判断最终符号
        m_is_neg = !opt[0] && (m_n_in[31] ^ m_d_in[31]) && !m_lzc_zero && !m_d_one;

        // 选择商
        m_q_mux = m_p[32] ? m_qm : m_q;

        // 商进行符号修正
        m_res_q = m_is_neg ? ~m_q_mux + 1 : m_q_mux;

        // 选择余数，并进行去规格化
        m_rem_mux = (m_p[32] ? m_adder_res[31:0] : m_p[31:0]) >> m_lzc_cnt;

        // 余数进行符号修正，余数的符号跟随被除数，与除数的符号无关
        // 除 0 另外计算
        m_res_rem =  m_lzc_zero ? m_adder_res[31:0] : !opt[0] && m_n_in[31] ? ~m_rem_mux + 1 : m_rem_mux;
    end

//-----------------------------------------------------------------
// Temporal logic
//-----------------------------------------------------------------

    // srt 流程
    always_ff @(posedge clock) begin
        if (reset) begin
            m_stat <= DIV_IDLE;
            m_cnt <= '0;
            m_ready <= 1'b0;
            m_p <= '0;
            // The idle remainder adder still sees this operand. Keep its
            // output defined before the first divide, including after flush.
            m_d_shft <= '0;
        end
        else begin
            case (m_stat)
                DIV_IDLE : begin
                    if (valid) begin
                        if (m_lzc_zero) begin
                            m_p[32] <= 1'b1;
                            m_ready <= 1'b1;
                            m_d_shft <= m_n_in;
                            m_stat <= DIV_DONE;
                        end
                        else if (m_d_one) begin
                            m_p <= '0;
                            m_ready <= 1'b1;
                            m_stat <= DIV_DONE;
                        end
                        else begin
                            m_d_shft <= m_d_abs << m_lzc_cnt;
                            // 部分余数初始化，最高位是符号位
                            m_p <= {1'b0, m_n_shft[63:32]};
                            // 保存剩余数据
                            m_n_rest <= m_n_shft[31:0];
                            m_stat <= DIV_WORK;
                        end
                    end
                end

                DIV_WORK : begin
                    // 忽略高位
                    m_p <= m_adder_res[32:0];
                    m_n_rest <= m_n_rest << 2;
                    m_cnt <= m_cnt + 1;
                    if (m_cnt == 4'b1111) begin
                        m_ready <= 1'b1;
                        m_stat <= DIV_DONE;
                    end
                end

                DIV_DONE : begin
                    // 等待 reset
                end

                default : m_stat <= DIV_IDLE;
            endcase
        end
    end


    // 更新商
    always_ff @(posedge clock) begin
        if (reset) begin
            // 每次开始除法时，商为 0，商减 1 为 -1
            m_q <= '0;
            m_qm <= 32'hFFFFFFFF;
        end
        else if (m_stat == DIV_IDLE && valid && m_d_one) begin
            // 判断正负 1 的情况
            m_q <= !opt[0] & m_d_in[31] ? m_n_neg : m_n_in;
        end
        else if (m_stat == DIV_WORK) begin
            // 商数字的最高位为 1 表示负数，低两位表示绝对值
            // 拼接低两位时，若需要借位就用上一轮的 m_qm，保持 m_qm = m_q - 1
            case (m_q_digit)
                // +2
                3'b010 : begin m_q  <= {m_q[29:0], 2'b10}; m_qm <= {m_q[29:0], 2'b01}; end
                // +1
                3'b001 : begin m_q  <= {m_q[29:0], 2'b01}; m_qm <= {m_q[29:0], 2'b00}; end
                // 0
                3'b000 : begin m_q  <= {m_q[29:0], 2'b00}; m_qm <= {m_qm[29:0], 2'b11}; end
                // -1
                3'b101 : begin m_q  <= {m_qm[29:0], 2'b11}; m_qm <= {m_qm[29:0], 2'b10}; end
                // -2
                3'b110 : begin m_q  <= {m_qm[29:0], 2'b10}; m_qm <= {m_qm[29:0], 2'b01}; end
                // err
                default : begin m_q  <= '0; m_qm <= 32'hFFFFFFFF; end
            endcase
        end
    end

//-----------------------------------------------------------------
// Instantiation
//-----------------------------------------------------------------

    // 3:7 商表
    darch_qtab darch_qtab (
        .d_msbs (m_qtab_d),
        .w_msbs (m_qtab_w),
        .q_digit(m_q_digit)
    );


    // 前导 0 计数器
    darch_lzc darch_lzc (
        .num (m_d_abs),
        .res (m_lzc_cnt),
        .zero(m_lzc_zero)
    );

endmodule
