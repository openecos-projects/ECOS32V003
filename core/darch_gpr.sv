module darch_gpr
(
    input   logic               clock,

    input   logic               ag_wen,
    input   logic   [4:0]       ag_waddr,
    input   logic   [31:0]      ag_wdata,

    input   logic   [1:0]       dg_ren,
    input   logic   [4:0]       dg_rs1_addr,
    input   logic   [4:0]       dg_rs2_addr,
    output  logic   [31:0]      ge_rs1_data,
    output  logic   [31:0]      ge_rs2_data
);

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

    reg     [31:0]      rf [31:0];

    // forwarding 信号
    logic               forward1;
    logic               forward2;

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    // 读操作
    always_comb begin
        ge_rs1_data = dg_ren[0] && dg_rs1_addr != 5'd0 ?
                (forward1 ? ag_wdata : rf[dg_rs1_addr]) : 32'd0;
        ge_rs2_data = dg_ren[1] && dg_rs2_addr != 5'd0 ?
                (forward2 ? ag_wdata : rf[dg_rs2_addr]) : 32'd0;
    end

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    // 转发，节省一个周期
    always_comb begin
        forward1 = (ag_wen && (dg_rs1_addr == ag_waddr));
        forward2 = (ag_wen && (dg_rs2_addr == ag_waddr));
    end

//-----------------------------------------------------------------
// State Machine
//-----------------------------------------------------------------

    always_ff @(posedge clock) begin
        if (ag_wen && (ag_waddr != '0)) begin
            rf[ag_waddr] <= ag_wdata;
        end
    end

endmodule
