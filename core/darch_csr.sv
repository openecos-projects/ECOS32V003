module darch_csr
(
    input   logic               clock,
    input   logic               reset,

    input   logic               ac_wen,
    input   logic   [11:0]      ac_waddr,
    input   logic   [31:0]      ac_wdata,

    input   logic               dc_ren,
    input   logic   [11:0]      dc_raddr,
    output  logic   [31:0]      ce_rdata,

    input   logic   [31:0]      end_pc,
    input   logic   [31:0]      end_inst,
    input   logic   [31:0]      end_addr,

    // 给 EXU 的中断使能信号
    output  logic               ce_intr_en,
    output  logic   [3:0]       ce_intr_code,

    input   logic               clint_sip,
    input   logic               clint_tip,
    input   logic               plic_eip,

    input   logic               err_refresh,
    input   logic               err_intr,
    input   logic               err_except,
    input   logic   [3:0]       err_code,

    output  logic   [31:0]      cf_epc,
    output  logic   [31:0]      cf_tvec,

    input   logic               err_ret
);

//-----------------------------------------------------------------
// Local Params
//-----------------------------------------------------------------

    // csr 名称对应地址
    typedef enum logic [11:0] {
        CSR_MSTATUS     = 12'h300,
        CSR_MISA        = 12'h301,
        CSR_MIE         = 12'h304,
        CSR_MTVEC       = 12'h305,
        CSR_MSCRATCH    = 12'h340,
        CSR_MEPC        = 12'h341,
        CSR_MCAUSE      = 12'h342,
        CSR_MTVAL       = 12'h343,
        CSR_MIP         = 12'h344,
        CSR_MVENDORID   = 12'hf11,
        CSR_MARCHID     = 12'hf12
    } csr_name_t;


    // RISC-V 异常码
    typedef enum logic [3:0] {
        CSR_ERR_INST            = 4'd0,
        CSR_ERR_INST_ACCESS     = 4'd1,
        CSR_ERR_ILLEGAL_INST    = 4'd2,
        CSR_ERR_BREAKPOINT      = 4'd3,
        CSR_ERR_LOAD_ADDR       = 4'd4,
        CSR_ERR_LOAD_ACCESS     = 4'd5,
        CSR_ERR_STORE_ADDR      = 4'd6,
        CSR_ERR_STORE_ACCESS    = 4'd7,
        CSR_ERR_ECALL_U         = 4'd8,
        CSR_ERR_ECALL_S         = 4'd9,
        CSR_ERR_ECALL_M         = 4'd11,
        CSR_ERR_INST_PAGE       = 4'd12,
        CSR_ERR_LOAD_PAGE       = 4'd13,
        CSR_ERR_STORE_PAGE      = 4'd15
    } csr_ecode_t;

//-----------------------------------------------------------------
// Register / Wire
//-----------------------------------------------------------------

// ----------------------- csr 寄存器 -------------------------

    reg     [31:0]      m_mepc;
    reg     [31:0]      m_mtvec;
    reg     [31:0]      m_mtval;
    reg     [31:0]      m_mcause;
    reg     [31:0]      m_mscratch;

    // mstatus
    reg                 m_mstatus_mie;  // 全局中断使能
    reg                 m_mstatus_mpie;
    logic   [1:0]       m_mstatus_mpp;
    logic   [31:0]      m_mstatus;

    // mip :: interrupt pending
    logic               m_mip_mtip;
    logic               m_mip_meip;
    logic               m_mip_msip;
    logic   [31:0]      m_mip;

    // mie :: interrupt enable
    reg                 m_mie_mtie;
    reg                 m_mie_msie;
    reg                 m_mie_meie;
    logic   [31:0]      m_mie;

    logic   [31:0]      m_misa;

    // mvendorid marchid
    logic   [31:0]      m_mvendorid;
    logic   [31:0]      m_marchid;

// ----------------------- 内部控制信号 -----------------------

    logic               m_trap;

    // forwarding 信号
    logic               forward;

//-----------------------------------------------------------------
// External Interface
//-----------------------------------------------------------------

    // csr 读
    always_comb begin
        ce_rdata = '0;

        if (forward) begin
            ce_rdata = ac_wdata;
        end
        else if (dc_ren) begin
            case (csr_name_t'(dc_raddr))
                CSR_MSTATUS: ce_rdata = m_mstatus;

                CSR_MISA : ce_rdata = m_misa;

                CSR_MIE : ce_rdata = m_mie;

                CSR_MTVEC : ce_rdata = m_mtvec;

                CSR_MSCRATCH : ce_rdata = m_mscratch;

                CSR_MEPC : ce_rdata = m_mepc;

                CSR_MCAUSE : ce_rdata = m_mcause;

                CSR_MTVAL: ce_rdata = m_mtval;

                CSR_MIP : ce_rdata = m_mip;

                CSR_MVENDORID : ce_rdata = m_mvendorid;

                CSR_MARCHID : ce_rdata = m_marchid;

                default : ; // do nothing
            endcase
        end
    end


    // tarp 信号
    always_comb begin
        cf_epc     = err_ret ? m_mepc : '0;
        cf_tvec    = m_trap ? m_mtvec : '0;

        ce_intr_en     = m_mstatus_mie ?
                    (m_mip_meip && m_mie_meie) ||
                    (m_mip_msip && m_mie_msie) ||
                    (m_mip_mtip && m_mie_mtie) : '0;
        ce_intr_code   = m_mstatus_mie ?
                    (m_mip_meip && m_mie_meie) ? 4'd11 :
                    (m_mip_msip && m_mie_msie) ? 4'd3 :
                    (m_mip_mtip && m_mie_mtie) ? 4'd7 : '0 : '0;
    end

//-----------------------------------------------------------------
// Comb Logic
//-----------------------------------------------------------------

    // csr 寄存器控制
    always_comb begin
        m_mip_msip = clint_sip;
        m_mip_mtip = clint_tip;
        m_mip_meip = plic_eip;

        m_mstatus_mpp = 2'b11;
        m_mstatus = '0;
        m_mstatus[3] = m_mstatus_mie;
        m_mstatus[7] = m_mstatus_mpie;
        m_mstatus[12:11] = m_mstatus_mpp;

        m_mie = '0;
        m_mie[3] = m_mie_msie;
        m_mie[7] = m_mie_mtie;
        m_mie[11] = m_mie_meie;

        m_mip = '0;
        m_mip[3] = m_mip_msip;
        m_mip[7] = m_mip_mtip;
        m_mip[11] = m_mip_meip;

        m_misa = 32'h4000_1101; // RV32IMA

        m_mvendorid = 32'h7973_7978;
        m_marchid = 32'd25040111;
    end


    // trap 控制
    always_comb begin
        m_trap = err_refresh && (err_intr || err_except);
    end


    // csr 转发操作
    always_comb begin
        forward = (dc_ren && ac_wen && (dc_raddr == ac_waddr));
    end

//-----------------------------------------------------------------
// State Machine
//-----------------------------------------------------------------

    always_ff @(posedge clock) begin
        if (reset) begin
            m_mstatus_mie <= 1'b0;
            m_mstatus_mpie <= 1'b0;
            m_mie_msie <= 1'b0;
            m_mie_mtie <= 1'b0;
            m_mie_meie <= 1'b0;
            m_mtvec <= '0;
        end
        else if (err_ret) begin
            m_mstatus_mie <= m_mstatus_mpie;
            m_mstatus_mpie <= 1'b1;
        end
        else if (m_trap) begin
            m_mepc <= end_pc;
            m_mstatus_mie <= 1'b0;
            m_mstatus_mpie <= m_mstatus_mie;
            m_mcause <= {err_intr, 27'b0, err_code};

            // 异常错误参数写入
            if (err_except) begin
                case (csr_ecode_t'(err_code))
                    CSR_ERR_INST,
                    CSR_ERR_INST_ACCESS,
                    CSR_ERR_INST_PAGE:
                        m_mtval <= end_pc;

                    CSR_ERR_ILLEGAL_INST:
                        m_mtval <= end_inst;

                    CSR_ERR_LOAD_ADDR,
                    CSR_ERR_LOAD_ACCESS,
                    CSR_ERR_LOAD_PAGE,
                    CSR_ERR_STORE_ADDR,
                    CSR_ERR_STORE_ACCESS,
                    CSR_ERR_STORE_PAGE:
                        m_mtval <= end_addr;

                    CSR_ERR_BREAKPOINT,
                    CSR_ERR_ECALL_M,
                    CSR_ERR_ECALL_S,
                    CSR_ERR_ECALL_U:
                        m_mtval <= '0;

                    default:
                        m_mtval <= '0;
                endcase
            end
            else if (err_intr) m_mtval <= '0;
        end
        else if (ac_wen) begin
            case (csr_name_t'(ac_waddr))
                CSR_MSTATUS: begin
                    m_mstatus_mie <= ac_wdata[3];
                    m_mstatus_mpie <= ac_wdata[7];
                end

                CSR_MISA : ; // do nothing

                CSR_MIE : begin
                    m_mie_msie <= ac_wdata[3];
                    m_mie_mtie <= ac_wdata[7];
                    m_mie_meie <= ac_wdata[11];
                end

                CSR_MTVEC : m_mtvec <= ac_wdata;

                CSR_MSCRATCH : m_mscratch <= ac_wdata;

                CSR_MEPC : m_mepc <= ac_wdata;

                CSR_MCAUSE : m_mcause <= ac_wdata;

                CSR_MTVAL: m_mtval <= ac_wdata;

                CSR_MIP : ; // do nothing

                CSR_MVENDORID : ; // do nothing

                CSR_MARCHID : ; // do nothing

                default : ; // do nothing
            endcase
        end
    end


endmodule
