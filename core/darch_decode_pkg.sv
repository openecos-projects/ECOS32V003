package darch_decode_pkg;
    
//-----------------------------------------------------------------
// Typedef
//-----------------------------------------------------------------

    typedef enum logic [6:0] {
        IDU_OPIMM   =   7'b0010011,
        IDU_OP      =   7'b0110011,
        IDU_AUIPC   =   7'b0010111,
        IDU_LUI     =   7'b0110111,
        IDU_JALR    =   7'b1100111,
        IDU_JAL     =   7'b1101111,
        IDU_STORE   =   7'b0100011,
        IDU_LOAD    =   7'b0000011,
        IDU_BRANCH  =   7'b1100011,
        IDU_MISCMEM =   7'b0001111,
        IDU_SYSTEM  =   7'b1110011,
        IDU_AMO     =   7'b0101111
    } idu_opcode_t;


    // exu idu 交互用
    typedef struct packed {
        // csr 读取
        logic               csr_ren;
        logic   [11:0]      csr_raddr;

        // gpr 读取
        logic   [1:0]       gpr_ren;
        logic   [4:0]       gpr_rs1;
        logic   [4:0]       gpr_rs2;

        // alu 操作
        logic               alu_en;
        logic               alu_mdu;
        logic   [2:0]       alu_args;
        logic   [3:0]       alu_opt;
        logic   [31:0]      imm;

        logic               sign;       // 指示内存或 alu 按有符号数操作
        logic               fencei;     // 指示 fencei 指令
        logic               jump;       // 指示 jal jalr 指令

        // 访存操作
        logic   [1:0]       mem_opt;
        logic               mem_en;
        logic               mem_type;   // 0 load   1 store
        logic   [2:0]       mem_amo;

        // gpr 写入
        logic               gpr_wen;
        logic   [4:0]       gpr_rd;

        // csr 写入
        logic               csr_wen;
        logic   [11:0]      csr_waddr;

        // 指令异常
        logic               err;
        logic   [3:0]       err_code;

        // pc 更新操作
        logic               pc_opt;
        logic   [31:0]      pc;
        logic   [31:0]      inst;
    } decode_t;


    // I type 指令各个字段
    typedef struct packed {
        logic [11:0] imm;
        logic [4:0]  rs1;
        logic [2:0]  funct3;
        logic [4:0]  rd;
        logic [6:0]  opcode;
    } i_type;


    // R type 指令各个字段
    typedef struct packed {
        logic [6:0]  funct7;
        logic [4:0]  rs2;
        logic [4:0]  rs1;
        logic [2:0]  funct3;
        logic [4:0]  rd;
        logic [6:0]  opcode;
    } r_type;


    // J U type 指令各个字段
    typedef struct packed {
        logic [19:0] imm;
        logic [4:0]  rd;
        logic [6:0]  opcode;
    } ju_type;


    // S B type 指令各个字段
    typedef struct packed {
        logic [11:0] imm;
        logic [4:0]  rs2;
        logic [4:0]  rs1;
        logic [2:0]  funct3;
        logic [6:0]  opcode;
    } sb_type;

//-----------------------------------------------------------------
// Function
//-----------------------------------------------------------------
    
// ------------------------ 指令类型解析 --------------------------

    // I type 指令解码
    function automatic i_type inst_type_i (logic [31:0] inst);
        return i_type'(inst);
    endfunction : inst_type_i


    // R type 指令解码
    function automatic r_type inst_type_r(logic [31:0] inst);
        return r_type'(inst);
    endfunction : inst_type_r 


    // U type 指令解码
    function automatic ju_type inst_type_u(logic [31:0] inst);
        return ju_type'(inst); 
    endfunction : inst_type_u


    // S type 指令解码
    function automatic sb_type inst_type_s(logic [31:0] inst);
        sb_type result;
        result.imm = {inst[31:25], inst[11:7]};
        result.rs2 = inst[24:20];
        result.rs1 = inst[19:15];
        result.funct3 = inst[14:12];
        result.opcode = inst[6:0];
        return result;
    endfunction : inst_type_s

    
    // B type 指令解码
    // imm 应该经过符号扩展，并且最低位是 0
    function automatic sb_type inst_type_b(logic [31:0] inst);
        sb_type result;
        result.imm = {inst[31], inst[7], inst[30:25], inst[11:8]};
        result.rs2 = inst[24:20];
        result.rs1 = inst[19:15];
        result.funct3 = inst[14:12];
        result.opcode = inst[6:0];
        return result;
    endfunction : inst_type_b


    // J type 指令解码
    // imm 应该经过符号扩展，并且最低位是 0
    function automatic ju_type inst_type_j(logic [31:0] inst);
        ju_type result;
        result.imm = {inst[31], inst[19:12], inst[20], inst[30:21]};
        result.rd = inst[11:7];
        result.opcode = inst[6:0];
        return result;
    endfunction : inst_type_j

// ------------------------ decode_t 生成 -------------------------

    // opcode :: OPIMM 解码 
    function automatic decode_t decode_opimm(logic [31:0] inst);
        decode_t result;
        i_type fields;

        fields = inst_type_i(inst);
        result = '0;
        result.err = 1'b1;
        result.imm = {{20{fields.imm[11]}}, fields.imm};

        if (fields.opcode == IDU_OPIMM) begin
            case (fields.funct3)
                // addi
                3'b000 : begin result.err = 1'b0; result.alu_opt = 4'b0000; end

                // slti
                3'b010 : begin result.err = 1'b0; result.alu_opt = 4'b0110; result.sign = 1'b1; end

                // sltiu
                3'b011 : begin result.err = 1'b0; result.alu_opt = 4'b0110; end

                // xori
                3'b100 : begin result.err = 1'b0; result.alu_opt = 4'b0011; end

                // ori
                3'b110 : begin result.err = 1'b0; result.alu_opt = 4'b0010; end

                // andi
                3'b111 : begin result.err = 1'b0; result.alu_opt = 4'b0001; end

                // slli
                3'b001 : begin 
                    if (fields.imm[11:5] == '0) begin
                        result.err = 1'b0;
                        result.alu_opt = 4'b0100;
                        result.imm = {27'd0, fields.imm[4:0]};
                    end
                    else result.err_code =4'd2;
                end

                // srli / srai
                3'b101 : begin 
                    if (fields.imm[11:5] == '0) begin
                        result.err = 1'b0; 
                        result.alu_opt = 4'b0101; 
                        result.imm = {27'd0, fields.imm[4:0]}; 
                    end
                    else if (fields.imm[11:5] == 7'b0100000) begin
                        result.err = 1'b0;
                        result.alu_opt = 4'b1101;
                        result.imm = {27'd0, fields.imm[4:0]};
                    end
                    else result.err_code = 4'd2;
                end
                
                default: result.err_code = 4'd2;
            endcase
        end
        else result.err_code = 4'd2;

        if (!result.err) begin
            result.gpr_ren = 2'b01;
            result.gpr_rs1 = fields.rs1;
            result.gpr_rd = fields.rd;
            result.gpr_wen = 1'b1;
            result.alu_en = 1'b1;
            result.alu_args = 3'b001;
            result.pc_opt = 1'b1;
        end
        
        return result;
    endfunction : decode_opimm


    // opcode :: OP 解码 
    function automatic decode_t decode_op(logic [31:0] inst);
        decode_t result;
        r_type fields;

        fields = inst_type_r(inst);
        result = '0;
        result.err = 1'b1;

        if (fields.opcode == IDU_OP) begin
            case (fields.funct7)
                7'b0000000: begin
                    case (fields.funct3)
                        // add
                        3'b000: begin result.err = 1'b0; result.alu_opt = 4'b0000; end

                        // sll
                        3'b001: begin result.err = 1'b0; result.alu_opt = 4'b0100; end

                        // slt
                        3'b010: begin result.err = 1'b0; result.alu_opt = 4'b0110; result.sign = 1'b1; end

                        // sltu
                        3'b011: begin result.err = 1'b0; result.alu_opt = 4'b0110; end

                        // xor
                        3'b100: begin result.err = 1'b0; result.alu_opt = 4'b0011; end

                        // srl
                        3'b101: begin result.err = 1'b0; result.alu_opt = 4'b0101; end

                        // or
                        3'b110: begin result.err = 1'b0; result.alu_opt = 4'b0010; end

                        // and
                        3'b111: begin result.err = 1'b0; result.alu_opt = 4'b0001; end

                        default: result.err_code = 4'd2;
                    endcase
                end

                7'b0100000: begin
                    case (fields.funct3)
                        // sub
                        3'b000: begin result.err = 1'b0; result.alu_opt = 4'b1000; end

                        // sra
                        3'b101: begin result.err = 1'b0; result.alu_opt = 4'b1101; end

                        default: result.err_code = 4'd2;
                    endcase
                end

                // 乘除法相关指令
                7'b0000001: begin result.err = 1'b0; result.alu_mdu = 1'b1; result.alu_opt = {1'b0, fields.funct3}; end

                default: result.err_code = 4'd2;
            endcase
        end
        else result.err_code = 4'd2;
        
        if (!result.err) begin
            result.gpr_ren = 2'b11;
            result.gpr_rs1 = fields.rs1;
            result.gpr_rs2 = fields.rs2;
            result.gpr_rd = fields.rd;
            result.gpr_wen = 1'b1;
            result.alu_en = 1'b1;
            result.alu_args = 3'b000;
            result.pc_opt = 1'b1;
        end

        return result;
    endfunction : decode_op


    // opcode :: AUIPC / LUI 解码 
    function automatic decode_t decode_auipc_lui(logic [31:0] inst);
        decode_t result;
        ju_type fields;

        fields = inst_type_u(inst);
        result = '0;
        result.err = 1'b1;

        if (fields.opcode == IDU_LUI) begin
            result.err = 1'b0;
            result.alu_opt = '0;
            result.alu_args = 3'b001;
            result.alu_en = 1'b1;
        end
        else if (fields.opcode == IDU_AUIPC) begin
            result.err = 1'b0;
            result.alu_args = 3'b010;
            result.alu_opt = '0;
            result.alu_en = 1'b1;
        end 
        else result.err_code = 4'd2;

        if (!result.err) begin
            result.gpr_rd = fields.rd;
            result.gpr_wen = 1'b1;
            result.pc_opt = 1'b1;
            result.imm = {fields.imm, 12'd0};
        end

        return result;
    endfunction : decode_auipc_lui


    // opcode :: JAL 解码 
    function automatic decode_t decode_jal(logic [31:0] inst);
        decode_t result;
        ju_type fields;

        fields = inst_type_j(inst);
        result = '0;
        result.err = 1'b1;

        if (fields.opcode == IDU_JAL) begin
            result.err = 1'b0;
            result.jump = 1'b1;
            result.gpr_rd = fields.rd;
            result.gpr_wen = 1'b1;
            result.alu_en = 1'b1;
            result.alu_args = 3'b010;
            result.alu_opt = 4'b0000;
            result.imm = {{11{fields.imm[19]}}, fields.imm, 1'b0};
            result.pc_opt = 1'b1;
        end
        else result.err_code = 4'd2;

        return result;
    endfunction : decode_jal


    // opcode :: JALR 解码 
    function automatic decode_t decode_jalr(logic [31:0] inst);
        decode_t result;
        i_type fields;

        fields = inst_type_i(inst);
        result = '0;
        result.err = 1'b1;

        if ((fields.opcode == IDU_JALR) && (fields.funct3 == 3'b000)) begin
            result.err = 1'b0;
            result.jump = 1'b1;
            result.gpr_ren = 2'b01;
            result.gpr_rs1 = fields.rs1;
            result.gpr_rd = fields.rd;
            result.gpr_wen = 1'b1;
            result.alu_en = 1'b1;
            result.alu_args = 3'b001;
            result.alu_opt = 4'b0000;
            result.imm = {{20{fields.imm[11]}}, fields.imm};
            result.pc_opt = 1'b1;
        end
        else result.err_code = 4'd2;

        return result;
    endfunction : decode_jalr


    // opcode :: LOAD 解码
    function automatic decode_t decode_load(logic [31:0] inst);
        decode_t result;
        i_type fields;

        fields = inst_type_i(inst);
        result = '0;
        result.err = 1'b1;
        result.imm = {{20{fields.imm[11]}}, fields.imm};

        if (fields.opcode == IDU_LOAD) begin
            case (fields.funct3)
                // lb
                3'b000 : begin result.err = 1'b0; result.mem_opt = 2'b00; result.sign = 1'b1; end

                // lh
                3'b001 : begin result.err = 1'b0; result.mem_opt = 2'b01; result.sign = 1'b1; end

                // lw
                3'b010 : begin result.err = 1'b0; result.mem_opt = 2'b10; end

                // lbu
                3'b100 : begin result.err = 1'b0; result.mem_opt = 2'b00; end

                // lhu
                3'b101 : begin result.err = 1'b0; result.mem_opt = 2'b01; end

                default: result.err_code = 4'd2;
            endcase
        end
        else result.err_code = 4'd2;

        if (!result.err) begin
            result.gpr_ren = 2'b01;
            result.gpr_rs1 = fields.rs1;
            result.gpr_rd = fields.rd;
            result.gpr_wen = 1'b1;
            result.alu_en = 1'b1;
            result.alu_args = 3'b001;
            result.alu_opt = 4'b0000;
            result.mem_en = 1'b1;
            result.mem_type = 1'b0;
            result.pc_opt = 1'b1;
        end

        return result;
    endfunction : decode_load


    // opcode :: STORE 解码
    function automatic decode_t decode_store(logic [31:0] inst);
        decode_t result;
        sb_type fields;

        fields = inst_type_s(inst);
        result = '0;
        result.err = 1'b1;

        if (fields.opcode == IDU_STORE) begin
            case (fields.funct3)
                // sb
                3'b000 : begin result.err = 1'b0; result.mem_opt = 2'b00; end

                // sh
                3'b001 : begin result.err = 1'b0; result.mem_opt = 2'b01; end

                // sw
                3'b010 : begin result.err = 1'b0; result.mem_opt = 2'b10; end

                default: result.err_code = 4'd2;
            endcase
        end
        else result.err_code = 4'd2;

        if (!result.err) begin
            result.gpr_ren = 2'b11;
            result.gpr_rs1 = fields.rs1;
            result.gpr_rs2 = fields.rs2;
            result.alu_en = 1'b1;
            result.alu_args = 3'b001;
            result.alu_opt = 4'b0000;
            result.mem_en = 1'b1;
            result.mem_type = 1'b1;
            result.pc_opt = 1'b1;
            result.imm = {{20{fields.imm[11]}}, fields.imm};
        end

        return result;
    endfunction : decode_store


    // opcode :: BRANCH 解码
    function automatic decode_t decode_branch(logic [31:0] inst);
        decode_t result;
        sb_type fields;

        fields = inst_type_b(inst);
        result = '0;
        result.err = 1'b1;

        if (fields.opcode == IDU_BRANCH) begin
            case (fields.funct3)
                // beq
                3'b000 : begin result.err = 1'b0; result.alu_opt = 4'b0111; end

                // bne
                3'b001 : begin result.err = 1'b0; result.alu_opt = 4'b1111; end

                // blt
                3'b100 : begin result.err = 1'b0; result.alu_opt = 4'b0110; result.sign = 1'b1; end

                // bge
                3'b101 : begin result.err = 1'b0; result.alu_opt = 4'b1110; result.sign = 1'b1; end

                // bltu
                3'b110 : begin result.err = 1'b0; result.alu_opt = 4'b0110; end

                // bgeu
                3'b111 : begin result.err = 1'b0; result.alu_opt = 4'b1110; end

                default: result.err_code = 4'd2;
            endcase
        end
        else result.err_code = 4'd2;

        if (!result.err) begin
            result.gpr_ren = 2'b11;
            result.gpr_rs1 = fields.rs1;
            result.gpr_rs2 = fields.rs2;
            result.alu_en = 1'b1;
            result.alu_args = 3'b000;
            result.imm = {{19{fields.imm[11]}}, fields.imm, 1'b0};
            result.pc_opt = 1'b0;
            result.jump = 1'b1;
        end

        return result;
    endfunction : decode_branch


    // opcode :: SYSTEM 解码
    function automatic decode_t decode_system(logic [31:0] inst);
        decode_t result;
        i_type fields;

        fields = inst_type_i(inst);
        result = '0;
        result.err = 1'b1;

        if (fields.opcode == IDU_SYSTEM) begin
            if (fields.funct3 == 3'b000) begin
                case (inst)
                    32'h0000_0073: result.err_code = 4'd11; // ECALL
                    32'h0010_0073: result.err_code = 4'd3;  // EBREAK
                    
                    // MRET
                    32'h3020_0073: begin 
                        result.err = 1'b0; 
                        result.jump = 1'b1;
                    end      
                    
                    default: result.err_code = 4'd2;
                endcase
            end
            else begin
                case (fields.funct3[1:0])
                    // csrrw / csrrwi
                    2'b01 : begin 
                        result.err = 1'b0; 
                        result.alu_opt = 4'd0; 
                        result.alu_args = 3'b001;
                        result.csr_ren = fields.rd != '0;
                        result.csr_wen = 1'b1;
                    end

                    // csrrs / csrrsi
                    2'b10 : begin 
                        result.err = 1'b0; 
                        result.alu_opt = 4'b0010; 
                        result.alu_args = {2'b10, fields.funct3[2]}; 
                        result.csr_ren = 1'b1;
                        result.csr_wen = fields.rs1 != '0;
                    end
                    
                    // csrrc / csrrci
                    2'b11 : begin 
                        result.err = 1'b0; 
                        result.alu_opt = 4'b1001; 
                        result.alu_args = {2'b10, fields.funct3[2]};
                        result.csr_ren = 1'b1;
                        result.csr_wen = fields.rs1 != '0;
                    end 
                    
                    default: result.err_code = 4'd2;
                endcase
            end
        end
        else result.err_code = 4'd2;

        if (!result.err && |fields.funct3) begin
            result.pc_opt = 1'b1;
            result.csr_raddr = fields.imm;
            result.csr_waddr = fields.imm;
            result.gpr_ren = {1'b0, ~fields.funct3[2]};
            result.gpr_rs1 = fields.rs1;
            result.gpr_wen = 1'b1;
            result.gpr_rd = fields.rd;
            result.alu_en = 1'b1;
            result.imm = fields.funct3[2] ? {27'd0, fields.rs1} : '0;
        end

        return result;
    endfunction : decode_system


    // opcode :: MISCMEM 解码
    function automatic decode_t decode_miscmem(logic [31:0] inst);
        decode_t result;
        i_type fields;

        fields = inst_type_i(inst);
        result = '0;
        result.err = 1'b1;

        if (fields.opcode == IDU_MISCMEM) begin
            case (fields.funct3)
                // fence : 目前实现为 nop
                3'b000 : result.err = 1'b0;

                // fencei
                3'b001 : begin result.err = 1'b0; result.fencei = 1'b1; end

                default: result.err_code = 4'd2;
            endcase
        end
        else result.err_code = 4'd2;

        if (!result.err) begin
            result.pc_opt = 1'b1;
        end

        return result;
    endfunction : decode_miscmem


    // opcode :: AMO 解码
    function automatic decode_t decode_amo(logic [31:0] inst);
        decode_t result;
        r_type fields;

        fields = inst_type_r(inst);
        result = '0;
        result.err = 1'b1;

        if (fields.opcode == IDU_AMO && fields.funct3 == 3'b010) begin
            // 本核按顺序完成访存，aq、rl 不改变操作类型
            case (fields.funct7[6:2])
                // lr.w
                5'b00010 : begin
                    if (fields.rs2 == '0) begin
                        result.err = 1'b0;
                        result.mem_opt = 2'b10;
                        result.mem_amo = 3'b001;
                    end
                    else result.err_code = 4'd2;
                end

                // sc.w
                5'b00011 : begin result.err = 1'b0; result.mem_opt = 2'b11; result.mem_amo = 3'b001; end

                // amoswap.w
                5'b00001 : begin result.err = 1'b0; result.mem_opt = 2'b01; result.mem_amo = 3'b001; end

                // amoadd.w
                5'b00000 : begin result.err = 1'b0; result.mem_opt = 2'b01; result.mem_amo = 3'b010; end

                // amoxor.w
                5'b00100 : begin result.err = 1'b0; result.mem_opt = 2'b01; result.mem_amo = 3'b011; end

                // amoand.w
                5'b01100 : begin result.err = 1'b0; result.mem_opt = 2'b01; result.mem_amo = 3'b100; end

                // amoor.w
                5'b01000 : begin result.err = 1'b0; result.mem_opt = 2'b01; result.mem_amo = 3'b101; end

                // amomin.w
                5'b10000 : begin result.err = 1'b0; result.mem_opt = 2'b01; result.mem_amo = 3'b110; result.sign = 1'b1; end

                // amomax.w
                5'b10100 : begin result.err = 1'b0; result.mem_opt = 2'b01; result.mem_amo = 3'b111; result.sign = 1'b1; end

                // amominu.w
                5'b11000 : begin result.err = 1'b0; result.mem_opt = 2'b01; result.mem_amo = 3'b110; end

                // amomaxu.w
                5'b11100 : begin result.err = 1'b0; result.mem_opt = 2'b01; result.mem_amo = 3'b111; end

                default: result.err_code = 4'd2;
            endcase
        end
        else result.err_code = 4'd2;

        if (!result.err) begin
            result.gpr_ren = 2'b11;
            result.gpr_wen = 1'b1;
            result.gpr_rs1 = fields.rs1;
            result.gpr_rs2 = fields.rs2;
            result.gpr_rd = fields.rd;
            result.mem_en = 1'b1;
            result.pc_opt = 1'b1;
        end

        return result;
    endfunction : decode_amo

endpackage : darch_decode_pkg
