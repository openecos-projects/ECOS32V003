//-----------------------------------------------------------------
// source : fdivsqrtuslc4cmp.sv
//
// Written:  David Harris David_Harris@hmc.edu, Katherine Parry me@KatherineParry.com, Cedar Turek cturek@hmc.edu 9 October 2022
// Modified: Kevin Kim, Alessandro Maiuolo
//
// Purpose: Comparator-based radix-4 quotient/root digit selection.
//
// Documentation: RISC-V System on Chip Design
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2022-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//-----------------------------------------------------------------

// Wally 商表的移植
// 针对我不使用 CAS 优化的情况进行了信号修剪
module darch_qtab
(
    input   logic           [2:0]   d_msbs,     // 规格化除数 1.xxx 中小数点后的 3 位
    input   logic signed    [6:0]   w_msbs,     // 旧部分余数乘 4 后取 4 位整数（含符号）和 3 位小数

    output  logic           [2:0]   q_digit     // 商数字
);

//-----------------------------------------------------------------
// Local Params
//-----------------------------------------------------------------

    // 每行给出对应商数字的下界，各列按 d_msbs 从 000 到 111 排列
    // 000 列中，选 2 的下界是 12，选 -1 的下界是 -13，不能直接取相反数
    localparam logic signed [6:0] pos_two_table [0:7] = '{ 12,  14,  16,  17,  18,  20,  22,  23};
    localparam logic signed [6:0] pos_one_table [0:7] = '{  4,   4,   6,   6,   6,   8,   8,   8};
    localparam logic signed [6:0] zero_table    [0:7] = '{ -4,  -4,  -6,  -6,  -6,  -8,  -8,  -8};
    localparam logic signed [6:0] neg_one_table [0:7] = '{-13, -14, -16, -17, -18, -20, -22, -23};

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    logic signed    [6:0]   m_min_pos_two;
    logic signed    [6:0]   m_min_pos_one;
    logic signed    [6:0]   m_min_zero;
    logic signed    [6:0]   m_min_neg_one;

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    // 根据除数高位选出四个分界值
    always_comb begin
        m_min_pos_two = pos_two_table[d_msbs];
        m_min_pos_one = pos_one_table[d_msbs];
        m_min_zero    = zero_table[d_msbs];
        m_min_neg_one = neg_one_table[d_msbs];
    end


    // 按有符号数从大到小比较，等于分界值时选较大的商数字
    always_comb begin
        if      (w_msbs >= m_min_pos_two) q_digit = 3'b010;
        else if (w_msbs >= m_min_pos_one) q_digit = 3'b001;
        else if (w_msbs >= m_min_zero)    q_digit = 3'b000;
        else if (w_msbs >= m_min_neg_one) q_digit = 3'b101;
        else                              q_digit = 3'b110;
    end

endmodule
