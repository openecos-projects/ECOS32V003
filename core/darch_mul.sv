module darch_mul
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

    // 基4 booth 控制字段
    typedef struct packed {
        logic one;
        logic two;
        logic neg;
    } booth_t;


    // csa 输出
    typedef struct packed {
        logic   [63:0]  sum;
        logic   [63:0]  carry;
    } csa_out_t;


    // 乘法状态机
    typedef enum logic [1:0] {
        MUL_IDLE = 2'd0,
        MUL_WORK,
        MUL_DONE
    } mul_stat_t;

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    logic   [33:0]      m_arg1;             // 符号拓展后的 arg1
    logic               m_extra17;          // 是否需要处理额外的第17组编码
    logic   [32:0]      m_booth;            // 进行基 4 booth 需要在末尾加0
    logic   [8:0]       m_booth_window;     // 每步只进行 1/4 的 booth 运算
    logic   [3:0]       m_neg;              // 记录每一个 booth 结果是否为负数

    logic   [33:0]      m_step_pp [0:3];    // 每一步生成的 4 个部分积
    logic   [63:0]      m_step_lpp [0:3];   // 部分积长度拓展

    // 华莱士树中间变量
    csa_out_t           m_middle [0:2];
    csa_out_t           m_csa_res;

    // 每步结果
    logic   [63:0]      m_step_sum;
    logic   [63:0]      m_step_carry;
    reg     [63:0]      m_sum;
    reg     [63:0]      m_carry;

    mul_stat_t          m_stat;
    reg     [1:0]       m_mul_cnt;          // 累加器

    logic   [63:0]      m_result;

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    always_comb begin
        ready = m_stat == MUL_DONE;
        m_result = m_sum + m_carry;
        res = opt == 2'b00 ? m_result[31:0] : m_result[63:32];
    end

//-----------------------------------------------------------------
// Function
//-----------------------------------------------------------------

    // booth 控制位计算
    function automatic booth_t booth_args(logic [2:0] code);
        booth_t result;
        result.one = code[1] ^ code[0];
        result.two = !result.one && (code[2] ^ code[1]);
        result.neg = code[2] && !(code[1] && code[0]);
        return result;
    endfunction : booth_args


    // 全加器 3 : 2 压缩器
    function automatic csa_out_t csa64 (
        input   logic   [63:0]      a,
        input   logic   [63:0]      b,
        input   logic   [63:0]      c
    );
        csa_out_t result;
        result.sum   = a ^ b ^ c;
        result.carry = ((a & b) | (a & c) | (b & c)) << 1;
        return result;
    endfunction : csa64

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    // 运算窗口选择
    always_comb begin
        m_booth = valid ? {arg2, 1'b0} : '0;

        case (m_mul_cnt)
            2'd0 : m_booth_window = m_booth[32:24];
            2'd1 : m_booth_window = m_booth[24:16];
            2'd2 : m_booth_window = m_booth[16:8];
            2'd3 : m_booth_window = m_booth[8:0];
            default: m_booth_window = '0;
        endcase
    end


    // 基4 booth 压缩部分积
    always_comb begin
        // 进行符号拓展
        m_arg1 = valid ? opt == 2'b11 ? {2'b0, arg1} : {{2{arg1[31]}}, arg1} : '0;

        // 因为我是从高位到低位进行计算的
        // 若是无符号数的运算并且 arg2 最高位是 1
        // 则 booth 首次（最高位）的计算需要考虑出现 001 编码（+M）的情况
        // 此时需要加上 arg1 << 32
        m_extra17 = opt[1] && arg2[31];

        for (int i = 0; i < 4; i++) begin
            logic   [33:0]      multiple;
            booth_t             bargs;

            bargs = booth_args(m_booth_window[(i << 1) +: 3]);

            // 计算部分积
            m_neg[i] = bargs.neg;
            multiple = ({34{bargs.one}} & m_arg1) | ({34{bargs.two}} & (m_arg1 << 1));
            m_step_pp[i] = multiple ^ {34{m_neg[i]}};

            // 对部分积进行符号拓展并乘4的i次方
            m_step_lpp[i] = {{30{m_step_pp[i][33]}}, m_step_pp[i]} << (i << 1);
        end
    end


    // 构建华莱士树，压缩部分积
    // m_pp_step[0]     ──┐
    // m_pp_step[1]     ──┼── CSA0 ── S0 ──┐
    // m_pp_step[2]     ──┘       └── C0 ──┤
    //                                     ├── CSA2 ── S2 ──┐
    // m_pp_step[3]     ──┐                │       └── C2 ──┤
    // m_step_sum       ──┼── CSA1 ── S1 ──┘                ├── CSA3 ── S3
    // m_step_carry     ──┘       └── C1 ───────────────────┘       └── C3
    always_comb begin
        m_step_sum = (m_stat == MUL_IDLE) && m_extra17 ? {24'b0, arg1, 8'b0} : {m_sum[55:0], 8'b0};
        m_step_carry = {
            m_carry[55:0],
            // 负数修正位
            1'b0, m_neg[3], 1'b0, m_neg[2],
            1'b0, m_neg[1], 1'b0, m_neg[0]
        };

        m_middle[0] = csa64(m_step_lpp[0], m_step_lpp[1], m_step_lpp[2]);
        m_middle[1] = csa64(m_step_lpp[3], m_step_sum, m_step_carry);
        m_middle[2] = csa64(m_middle[0].sum, m_middle[0].carry, m_middle[1].sum);
        m_csa_res = csa64(m_middle[1].carry, m_middle[2].sum, m_middle[2].carry);
    end

//-----------------------------------------------------------------
// Temporal logic
//-----------------------------------------------------------------

    // 状态更新
    always_ff @(posedge clock) begin
        if (reset || !valid) begin
            m_sum <= '0;
            m_carry <= '0;
            m_mul_cnt <= '0;
            m_stat <= MUL_IDLE;
        end
        else begin
            case (m_stat)
                MUL_IDLE : begin
                    m_stat <= MUL_WORK;
                    m_sum <= m_csa_res.sum;
                    m_mul_cnt <= 2'd1;
                    m_carry <= m_csa_res.carry;
                end

                MUL_WORK : begin
                    m_mul_cnt <= m_mul_cnt + 2'd1;
                    m_sum <= m_csa_res.sum;
                    m_carry <= m_csa_res.carry;
                    if (m_mul_cnt == 2'd3) m_stat <= MUL_DONE;
                end

                MUL_DONE : begin
                    // 等待重置
                end

                default: m_stat <= MUL_IDLE;
            endcase
        end
    end

endmodule
