import darch_decode_pkg::decode_t;

module darch_cpu
(
    input   logic           clock,
    input   logic           reset,

    input   logic           clint_sip,
    input   logic           clint_tip,
    input   logic           plic_eip,

    output  logic           pmc_inst_ok,    // cpu abt 握手
    output  logic           pmc_inst_mok,   // 访存指令访存完成，用于记录访存周期
    output  logic           pmc_inst_jmp,   // 是否触发跳转
    output  logic   [6:0]   pmc_inst_type,  // 指令类型

    axi_if.master           axi_m
);

    // (ifu : f)    (idu : d)   (exu : e)   (arbiter : a)
    // (csr : c)    (gpr : g)   (lsu : l)   (pmc : p)

//-----------------------------------------------------------------
// Logic Signal
//-----------------------------------------------------------------

    // ifu -> arbiter
    logic               fa_valid;
    logic   [31:0]      fa_addr;

    // arbiter -> ifu
    logic               af_ready;
    logic   [31:0]      af_inst;
    logic               af_err;
    logic   [31:0]      af_jmp_pc;

    // ifu -> idu
    logic               fd_valid;
    logic   [31:0]      fd_inst;
    logic   [31:0]      fd_pc;
    logic               fd_inst_err;
    logic   [3:0]       fd_inst_ecode;

    // idu -> ifu
    logic               df_ready;

    // idu -> exu
    logic               de_valid;
    decode_t            de_decode;

    // exu -> idu
    logic               ed_ready;

    // idu -> gpr
    logic   [1:0]       dg_ren;
    logic   [4:0]       dg_rs1_addr;
    logic   [4:0]       dg_rs2_addr;

    // gpr -> exu
    logic   [31:0]      ge_rs1_data;
    logic   [31:0]      ge_rs2_data;

    // idu -> csr
    logic               dc_ren;
    logic   [11:0]      dc_raddr;

    // csr -> exu
    logic   [31:0]      ce_rdata;
    logic               ce_intr_en;
    logic   [3:0]       ce_intr_code;

    // exu -> arbiter
    logic               ea_valid;

    logic               ea_gpr_e;
    logic   [4:0]       ea_gpr_a;
    logic   [31:0]      ea_gpr_d;

    logic               ea_csr_e;
    logic   [11:0]      ea_csr_a;
    logic   [31:0]      ea_csr_d;

    logic               ea_mem_e;
    logic               ea_mem_w;
    logic   [1:0]       ea_mem_m;
    logic               ea_mem_s;
    logic   [31:0]      ea_mem_a;
    logic   [31:0]      ea_mem_d;
    logic   [2:0]       ea_amo_opt;
    logic   [31:0]      ea_amo_addr;    // 原子操作地址

    logic   [31:0]      ea_err_pc;
    logic   [31:0]      ea_err_inst;
    logic   [3:0]       ea_err_code;
    logic               ea_err_en;
    logic               ea_err_ret;

    logic   [31:0]      ea_jmp_pc;
    logic               ea_jmp_en;
    logic               ea_fencei;
    logic               ea_intr;

    // arbiter -> exu
    logic               ae_ready;
    logic               ae_wb_en;
    logic   [4:0]       ae_wb_gpr;

    // arbiter -> lsu
    logic               al_rvalid;
    logic   [31:0]      al_raddr;
    logic   [7:0]       al_rlen;
    logic               al_rburst;
    logic   [1:0]       al_rmask;
    logic               al_rsign;

    logic               al_wvalid;
    logic   [31:0]      al_wdata;
    logic   [31:0]      al_waddr;
    logic   [7:0]       al_wlen;
    logic               al_wburst;
    logic   [1:0]       al_wmask;

    // lsu -> arbiter
    logic               la_rready;
    logic   [31:0]      la_rdata;
    logic               la_rerr;

    logic               la_wready;
    logic               la_werr;
    logic               la_wfinish;

    // arbiter -> gpr
    logic               ag_wen;
    logic   [4:0]       ag_waddr;
    logic   [31:0]      ag_wdata;

    // arbiter -> csr
    logic               ac_wen;
    logic   [11:0]      ac_waddr;
    logic   [31:0]      ac_wdata;

    // csr -> ifu
    logic   [31:0]      cf_epc;
    logic   [31:0]      cf_tvec;

    // 全局指令提交与流水线控制信号
    logic   [31:0]      end_pc;
    logic   [31:0]      end_inst;
    logic   [31:0]      end_addr;

    logic               err_refresh;
    logic               err_intr;
    logic               err_except;
    logic   [3:0]       err_code;
    logic               err_ret;

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    always_comb begin
        pmc_inst_ok     = ea_valid && ae_ready;
        pmc_inst_jmp    = ea_jmp_en;
        pmc_inst_type   = ea_err_inst[6:0];
    end

//-----------------------------------------------------------------
// Instantiation
//-----------------------------------------------------------------

    // IFU
    darch_ifu ifu
    (
        .clock          (clock),
        .reset          (reset),

        .fa_valid       (fa_valid),
        .af_ready       (af_ready),
        .fa_addr        (fa_addr),
        .af_inst        (af_inst),
        .af_err         (af_err),

        .fd_valid       (fd_valid),
        .df_ready       (df_ready),
        .fd_inst        (fd_inst),
        .fd_pc          (fd_pc),
        .fd_inst_err    (fd_inst_err),
        .fd_inst_ecode  (fd_inst_ecode),

        .err_refresh    (err_refresh),
        .af_jmp_pc      (af_jmp_pc),
        .err_except     (err_except),
        .err_intr       (err_intr),
        .cf_tvec        (cf_tvec),
        .err_ret        (err_ret),
        .cf_epc         (cf_epc)
    );


    // IDU
    darch_idu idu
    (
        .clock          (clock),
        .reset          (reset),

        .fd_valid       (fd_valid),
        .df_ready       (df_ready),
        .fd_inst        (fd_inst),
        .fd_pc          (fd_pc),
        .fd_inst_err    (fd_inst_err),
        .fd_inst_ecode  (fd_inst_ecode),

        .de_valid       (de_valid),
        .ed_ready       (ed_ready),
        .de_decode      (de_decode),

        .dg_ren         (dg_ren),
        .dg_rs1_addr    (dg_rs1_addr),
        .dg_rs2_addr    (dg_rs2_addr),

        .dc_ren         (dc_ren),
        .dc_raddr       (dc_raddr),

        .err_refresh    (err_refresh)
    );


    // GPR
    darch_gpr gpr
    (
        .clock          (clock),

        .ag_wen         (ag_wen),
        .ag_waddr       (ag_waddr),
        .ag_wdata       (ag_wdata),

        .dg_ren         (dg_ren),
        .dg_rs1_addr    (dg_rs1_addr),
        .dg_rs2_addr    (dg_rs2_addr),
        .ge_rs1_data    (ge_rs1_data),
        .ge_rs2_data    (ge_rs2_data)
    );


    // CSR
    darch_csr csr
    (
        .clock          (clock),
        .reset          (reset),

        .ac_wen         (ac_wen),
        .ac_waddr       (ac_waddr),
        .ac_wdata       (ac_wdata),

        .dc_ren         (dc_ren),
        .dc_raddr       (dc_raddr),
        .ce_rdata       (ce_rdata),

        .end_pc         (end_pc),
        .end_inst       (end_inst),
        .end_addr       (end_addr),

        .ce_intr_en     (ce_intr_en),
        .ce_intr_code   (ce_intr_code),

        .clint_sip      (clint_sip),
        .clint_tip      (clint_tip),
        .plic_eip       (plic_eip),

        .err_refresh    (err_refresh),
        .err_intr       (err_intr),
        .err_except     (err_except),
        .err_code       (err_code),

        .cf_epc         (cf_epc),
        .cf_tvec        (cf_tvec),

        .err_ret        (err_ret)
    );


    // EXU
    darch_exu exu
    (
        .clock          (clock),
        .reset          (reset),

        .de_valid       (de_valid),
        .ed_ready       (ed_ready),
        .de_decode      (de_decode),

        .ge_rs1_data    (ge_rs1_data),
        .ge_rs2_data    (ge_rs2_data),

        .ce_rdata       (ce_rdata),
        .ce_intr_en     (ce_intr_en),
        .ce_intr_code   (ce_intr_code),

        .ea_valid       (ea_valid),
        .ae_ready       (ae_ready),
        .ae_wb_en       (ae_wb_en),
        .ae_wb_gpr      (ae_wb_gpr),

        .ea_gpr_e       (ea_gpr_e),
        .ea_gpr_a       (ea_gpr_a),
        .ea_gpr_d       (ea_gpr_d),

        .ea_csr_e       (ea_csr_e),
        .ea_csr_a       (ea_csr_a),
        .ea_csr_d       (ea_csr_d),

        .ea_mem_e       (ea_mem_e),
        .ea_mem_w       (ea_mem_w),
        .ea_mem_m       (ea_mem_m),
        .ea_mem_s       (ea_mem_s),
        .ea_mem_a       (ea_mem_a),
        .ea_mem_d       (ea_mem_d),
        .ea_amo_opt     (ea_amo_opt),
        .ea_amo_addr    (ea_amo_addr),

        .ea_err_pc      (ea_err_pc),
        .ea_err_inst    (ea_err_inst),
        .ea_err_code    (ea_err_code),
        .ea_err_en      (ea_err_en),
        .ea_err_ret     (ea_err_ret),

        .ea_jmp_pc      (ea_jmp_pc),
        .ea_jmp_en      (ea_jmp_en),
        .ea_fencei      (ea_fencei),
        .ea_intr        (ea_intr),

        .err_refresh    (err_refresh)
    );


    // ARBITER
    darch_arbiter arbiter
    (
        .clock          (clock),
        .reset          (reset),

        .al_rvalid      (al_rvalid),
        .la_rready      (la_rready),
        .la_rdata       (la_rdata),
        .al_raddr       (al_raddr),
        .al_rlen        (al_rlen),
        .al_rburst      (al_rburst),
        .al_rmask       (al_rmask),
        .la_rerr        (la_rerr),
        .al_rsign       (al_rsign),

        .al_wvalid      (al_wvalid),
        .la_wready      (la_wready),
        .al_wdata       (al_wdata),
        .al_waddr       (al_waddr),
        .al_wlen        (al_wlen),
        .al_wburst      (al_wburst),
        .al_wmask       (al_wmask),
        .la_werr        (la_werr),
        .la_wfinish     (la_wfinish),

        .fa_valid       (fa_valid),
        .af_ready       (af_ready),
        .fa_addr        (fa_addr),
        .af_inst        (af_inst),
        .af_err         (af_err),

        .ea_valid       (ea_valid),
        .ae_ready       (ae_ready),
        .ae_wb_en       (ae_wb_en),
        .ae_wb_gpr      (ae_wb_gpr),

        .ea_gpr_e       (ea_gpr_e),
        .ea_gpr_a       (ea_gpr_a),
        .ea_gpr_d       (ea_gpr_d),

        .ea_csr_e       (ea_csr_e),
        .ea_csr_a       (ea_csr_a),
        .ea_csr_d       (ea_csr_d),

        .ea_mem_e       (ea_mem_e),
        .ea_mem_w       (ea_mem_w),
        .ea_mem_m       (ea_mem_m),
        .ea_mem_s       (ea_mem_s),
        .ea_mem_a       (ea_mem_a),
        .ea_mem_d       (ea_mem_d),
        .ea_amo_opt     (ea_amo_opt),
        .ea_amo_addr    (ea_amo_addr),

        .ea_err_pc      (ea_err_pc),
        .ea_err_inst    (ea_err_inst),
        .ea_err_code    (ea_err_code),
        .ea_err_en      (ea_err_en),
        .ea_err_ret     (ea_err_ret),

        .ea_jmp_pc      (ea_jmp_pc),
        .ea_jmp_en      (ea_jmp_en),
        .ea_fencei      (ea_fencei),
        .ea_intr        (ea_intr),

        .ag_wen         (ag_wen),
        .ag_waddr       (ag_waddr),
        .ag_wdata       (ag_wdata),

        .ac_wen         (ac_wen),
        .ac_waddr       (ac_waddr),
        .ac_wdata       (ac_wdata),

        .af_jmp_pc      (af_jmp_pc),

        .end_pc         (end_pc),
        .end_inst       (end_inst),
        .end_addr       (end_addr),

        .pmc_memery_ok  (pmc_inst_mok),

        .err_refresh    (err_refresh),
        .err_intr       (err_intr),
        .err_except     (err_except),
        .err_code       (err_code),
        .err_ret        (err_ret)
    );


    // LSU
    darch_lsu lsu
    (
        .clock          (clock),
        .reset          (reset),

        .al_rvalid      (al_rvalid),
        .la_rready      (la_rready),
        .la_rdata       (la_rdata),
        .al_raddr       (al_raddr),
        .al_rlen        (al_rlen),
        .al_rburst      (al_rburst),
        .al_rmask       (al_rmask),
        .la_rerr        (la_rerr),
        .al_rsign       (al_rsign),

        .al_wvalid      (al_wvalid),
        .la_wready      (la_wready),
        .al_wdata       (al_wdata),
        .al_waddr       (al_waddr),
        .al_wlen        (al_wlen),
        .al_wburst      (al_wburst),
        .al_wmask       (al_wmask),
        .la_werr        (la_werr),
        .la_wfinish     (la_wfinish),

        .axi_m          (axi_m)
    );

endmodule
