module darch_adder #
(
    parameter bit ND_OVER = 1,
    parameter int ARG_WIDTH = 32'd32
)
(
    input   logic                       sub,
    input   logic   [ARG_WIDTH-1 : 0]   arg1,
    input   logic   [ARG_WIDTH-1 : 0]   arg2,

    output  logic                       carry,
    output  logic                       over,
    output  logic   [ARG_WIDTH-1 : 0]   res
);

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    logic   [ARG_WIDTH-1 : 0]      m_adder_arg;

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    // 无符号数进位
    assign {carry, res} = arg1 + m_adder_arg + ARG_WIDTH'(sub);

    generate
        if (ND_OVER) begin : use_over
            assign over = (~(arg1[ARG_WIDTH-1] ^ m_adder_arg[ARG_WIDTH-1]))
                          && (arg1[ARG_WIDTH-1] ^ res[ARG_WIDTH-1]);
        end
        else begin : unuse_over
            assign over = '0;
        end
    endgenerate

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    // 减法等于加法操作数取反 + 1
    assign m_adder_arg = sub ? ~arg2 : arg2;

endmodule
