// Leading Zero Counter
// 前导 0 计数器
module darch_lzc
(
    input   logic   [31:0]      num,

    output  logic   [4:0]       res,    // 前导 0 个数
    output  logic               zero    // num 是否为 0
);

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    // 第一层，每 2 位一组
    logic           m_zero_2    [0:15];
    logic           m_cnt_2     [0:15];

    // 第二层，每 4 位一组
    logic           m_zero_4    [0:7];
    logic   [1:0]   m_cnt_4     [0:7];

    // 第三层，每 8 位一组
    logic           m_zero_8    [0:3];
    logic   [2:0]   m_cnt_8     [0:3];

    // 第四层，每 16 位一组
    logic           m_zero_16   [0:1];
    logic   [3:0]   m_cnt_16    [0:1];

    // 结果
    logic           m_zero;
    logic   [4:0]   m_cnt_32;

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    always_comb begin
        zero = m_zero;
        res = m_cnt_32;
    end

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    always_comb begin
        for (int i = 0; i < 16; i++) begin
            m_zero_2[i] = &(~num[(i << 1) +: 2]);
            m_cnt_2[i] = !num[(i << 1) + 1];
        end
    end


    // zero = high_zero && low_zero;
    // cnt  = {high_zero, high_zero ? low_cnt : high_cnt};
    always_comb begin
        for (int i = 0; i < 8; i++) begin
            m_zero_4[i] = m_zero_2[(i << 1)] && m_zero_2[(i << 1) + 1];
            m_cnt_4[i] = {m_zero_2[(i << 1) + 1], m_zero_2[(i << 1) + 1] ? m_cnt_2[(i << 1)] : m_cnt_2[(i << 1) + 1]};
        end

        for (int i = 0; i < 4; i++) begin
            m_zero_8[i] = m_zero_4[(i << 1)] && m_zero_4[(i << 1) + 1];
            m_cnt_8[i] = {m_zero_4[(i << 1) + 1], m_zero_4[(i << 1) + 1] ? m_cnt_4[(i << 1)] : m_cnt_4[(i << 1) + 1]};
        end

        for (int i = 0; i < 2; i++) begin
            m_zero_16[i] = m_zero_8[(i << 1)] && m_zero_8[(i << 1) + 1];
            m_cnt_16[i] = {m_zero_8[(i << 1) + 1], m_zero_8[(i << 1) + 1] ? m_cnt_8[(i << 1)] : m_cnt_8[(i << 1) + 1]};
        end

        m_zero = m_zero_16[1] & m_zero_16[0];
        m_cnt_32 = {m_zero_16[1], m_zero_16[1] ? m_cnt_16[0] : m_cnt_16[1]};
    end

endmodule
