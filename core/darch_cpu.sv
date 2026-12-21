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

    // (icache : ih)    (ifu : f)   (arbiter : a)   (idu : d) 
    // (csr : c)        (gpr : g)   (lsu : l)       (exu : e)
    // (pmc : p)

//-----------------------------------------------------------------
// Logic Signal
//-----------------------------------------------------------------

    // ifu -> icache
    logic               fih_valid;
    logic   [31:0]      fih_addr;

    // icache -> ifu
    logic               ihf_ready;
    logic   [31:0]      ihf_inst;
    logic               ihf_err;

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

    // icache -> arbiter
    logic               iha_rvalid;
    logic   [31:0]      iha_raddr;
    logic   [7:0]       iha_rlen;
    logic               iha_rburst;
    logic   [1:0]       iha_rmask;

    // arbiter -> icache
    logic               aih_rready;
    logic   [31:0]      aih_rdata;
    logic               aih_rerr;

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

    // arbiter -> ifu
    logic               af_jmp;
    logic   [31:0]      af_jmp_pc;

    // 全局指令提交与流水线控制信号
    logic   [31:0]      end_pc;
    logic   [31:0]      end_inst;
    logic   [31:0]      end_addr;

    logic               err_refresh;
    logic               err_intr;
    logic               err_except;
    logic   [3:0]       err_code;
    logic               err_ret;
    logic               icache_fence;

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

        .fih_valid      (fih_valid),
        .ihf_ready      (ihf_ready),
        .fih_addr       (fih_addr),
        .ihf_inst       (ihf_inst),
        .ihf_err        (ihf_err),

        .fd_valid       (fd_valid),
        .df_ready       (df_ready),
        .fd_inst        (fd_inst),
        .fd_pc          (fd_pc),
        .fd_inst_err    (fd_inst_err),
        .fd_inst_ecode  (fd_inst_ecode),

        .err_refresh    (err_refresh),
        .af_jmp         (af_jmp),
        .af_jmp_pc      (af_jmp_pc),
        .err_except     (err_except),
        .err_intr       (err_intr),
        .cf_tvec        (cf_tvec),
        .err_ret        (err_ret),
        .cf_epc         (cf_epc),
        .end_pc         (end_pc),
        .icache_fence   (icache_fence)
    );


    // ICACHE
    darch_icache #(
        .BLOCK_INSTS    (4),
        .BLOCK_NUMS     (2),
        .ICACHE_BURST   (0)
    ) icache
    (
        .clock          (clock),
        .reset          (reset),

        .fih_valid      (fih_valid),
        .ihf_ready      (ihf_ready),
        .fih_addr       (fih_addr),
        .ihf_inst       (ihf_inst),
        .ihf_err        (ihf_err),

        .iha_rvalid     (iha_rvalid),
        .aih_rready     (aih_rready),
        .aih_rdata      (aih_rdata),
        .iha_raddr      (iha_raddr),
        .iha_rlen       (iha_rlen),
        .iha_rburst     (iha_rburst),
        .iha_rmask      (iha_rmask),
        .aih_rerr       (aih_rerr),

        .icache_fence   (icache_fence),
        .err_refresh    (err_refresh)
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

        .iha_rvalid     (iha_rvalid),
        .aih_rready     (aih_rready),
        .aih_rdata      (aih_rdata),
        .iha_raddr      (iha_raddr),
        .iha_rlen       (iha_rlen),
        .iha_rburst     (iha_rburst),
        .iha_rmask      (iha_rmask),
        .aih_rerr       (aih_rerr),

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

        .af_jmp         (af_jmp),
        .af_jmp_pc      (af_jmp_pc),

        .end_pc         (end_pc),
        .end_inst       (end_inst),
        .end_addr       (end_addr),

        .pmc_memery_ok  (pmc_inst_mok),

        .err_refresh    (err_refresh),
        .err_intr       (err_intr),
        .err_except     (err_except),
        .err_code       (err_code),
        .err_ret        (err_ret),
        .icache_fence   (icache_fence)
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
