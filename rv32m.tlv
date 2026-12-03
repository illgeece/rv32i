\m4_TLV_version 1d: tl-x.org
\SV
m4_include_lib(['https://raw.githubusercontent.com/stevehoover/LF-Building-a-RISC-V-CPU-Core/main/lib/risc-v_shell_lib.tlv'])
m4_makerchip_module   // (Expanded in Nav-TLV pane.)
\TLV
   |cpu
      @0 //IF
         $reset = *reset;
         // PC Logic
         $bht_index_f[4:0] = $pc[6:2];
         $btb_hit_f = /btb[$bht_index_f]>>1$valid && (/btb[$bht_index_f]>>1$tag == $pc[31:7]);
         $pred_taken_f = $btb_hit_f && /bht[$bht_index_f]>>1$ctr[1];
         $br_predicted_pc_f[31:0] = /btb[$bht_index_f]>>1$value;

         $pc[31:0] = >>1$next_pc;
         $next_pc[31:0] = $reset ? 32'b0:
                          >>2$take_trap ? >>2$trap_target_pc:
                          >>2$valid_mispredicted ? (>>2$taken_br ? >>2$br_target_pc : >>2$pc + 32'b100) : //if branch prediction was wrong
                          >>1$valid_jal ? >>1$br_target_pc: // JAL resolves in ID
                          >>2$valid_jalr ? >>2$jalr_target_pc: // JALR resolves in EX
                          >>2$valid_mret ? >>2$mret_target_pc:
                          $pred_taken_f ? $br_predicted_pc_f:
                          $pc + 32'b100;
         $imem_in_range = $pc[31:21] == 11'b0; //2MiB

      @1 //ID
         `BOGUS_USE($is_mult $is_mulh $is_mulhu $is_mulhsu $is_div $is_divu $is_rem $is_remu $is_mulw $is_divw
                    $is_divuw $is_remw $is_remuw $is_m_instr $is_mul_instr $is_div_instr $m_rs1_signed
                    $m_rs2_signed $m_want_high $m_want_rem)
         //IMem Logic
         $imem_index[18:0] = $pc[20:2];  //19b: covers all 524288 words of the 2MiB range
         \SV_plus
            localparam IMEM_WORDS = 524288;
            logic [31:0] imem_array [0:IMEM_WORDS-1];
            assign $$imem_word[31:0] = imem_array[$imem_index];
         $instr[31:0] = $imem_in_range ? $imem_word : 32'b0; //illegal instr trap when out of range

         //exception handling signals
         $trap = $illegal_instr || $is_ecall || $is_ebreak;
         $trap_cause[31:0] = $is_ecall ? 32'd11:
                             $is_ebreak ? 32'd3:
                             32'd2;
         $on_path = !$reset //checks instructions that could remove instruction from path, referenced at earliest possible
                    && !>>1$valid_jal
                    && !>>1$valid_jalr && !>>2$valid_jalr
                    && !>>1$valid_mret && !>>2$valid_mret
                    && !>>1$valid_trap && !>>2$valid_trap
                    && !>>1$valid_mispredicted && !>>2$valid_mispredicted
                    && !>>1$valid_misaligned_id && !>>2$valid_misaligned_id
                    && !>>1$valid_misaligned_ex && !>>2$valid_misaligned_ex
                    && !>>1$valid_misaligned_mem && !>>2$valid_misaligned_mem;
         $valid = $on_path && !$trap;
         $valid_trap = $on_path && $trap;
         $valid_jal  = $valid && $is_jal;
         $valid_jalr = $valid && $is_jalr;
         $valid_mret = $valid && $is_mret;
         $valid_misaligned_id = $valid && $misaligned_id;
         $misaligned_id = $is_jal && ($br_target_pc[1:0] != 2'b00);
         $decode_valid = $is_lui || $is_auipc || $is_jal // instruction check catch all, compares funct7 and opcodes
                         || ($is_jalr && $funct3 == 3'b000)
                         || ($is_fence && $funct3 == 3'b000)
                         || $is_system || $is_beq || $is_bne || $is_blt || $is_bge || $is_bltu || $is_bgeu
                         || $is_lw || $is_lh || $is_lhu || $is_lb || $is_lbu
                         || $is_sw || $is_sh || $is_sb
                         || $is_addi || $is_slti || $is_sltiu || $is_xori || $is_ori || $is_andi
                         || (($is_slli || $is_srli || $is_srai) && $funct7_valid)
                         || (($is_add || $is_sub || $is_sll || $is_slt || $is_sltu || $is_xor || $is_srl || $is_sra || $is_or || $is_and) && $funct7_valid);
         $illegal_instr = ($is_csr && !$csr_addr_valid)
                          || ($csr_wr_req && $csr_addr[11:10] == 2'b11) //writing to a read only csr section
                          || ($is_system && !$is_csr && !$is_ecall && !$is_ebreak && !$is_mret && !$is_wfi) //unauthorized system instruction
                          || !$decode_valid;

         //branch history table and branch target buffer
         /bht[31:0]
            $my_update = |cpu>>1$retires && |cpu>>1$is_b_instr && (|cpu>>1$bht_index_f == #bht);
            $ctr[1:0] = |cpu$reset ? 2'b01:
                        $my_update ? (|cpu>>1$taken_br ? (>>1$ctr == 2'b11 ? 2'b11 : >>1$ctr + 2'b01):
                                                         (>>1$ctr == 2'b00 ? 2'b00 : >>1$ctr - 2'b01)):
                        $RETAIN;
         /btb[31:0]
            $my_update = |cpu>>1$retires && |cpu>>1$taken_br && (|cpu>>1$bht_index_f == #btb);
            $tag[24:0] = |cpu$reset ? 25'b0:
                         $my_update ? |cpu>>1$pc[31:7]:
                         $RETAIN;
            $valid = |cpu$reset ? 1'b0:
                     $my_update ? 1'b1:
                     $RETAIN;
            $value[31:0] = |cpu$reset ? 32'b0:
                           $my_update ? |cpu>>1$br_target_pc:
                           $RETAIN;

         //Decoding logic
         //splitting up instruction signal
         $funct7[6:0] = $instr[31:25];
         $funct3[2:0] = $instr[14:12];
         $rs1[4:0] = $instr[19:15];
         $rs2[4:0] = $instr[24:20];
         $rd[4:0] = $instr[11:7];
         $opcode[6:0] = $instr[6:0];
         $dec_bits[10:0] = {$instr[30], $instr[25], $funct3, $opcode};
         //determining instruction type (funct7[5]_funct7[0]_funct3_opcode)
         //Control
         $is_beq = $dec_bits ==? 11'bx_000_1100011;
         $is_bne = $dec_bits ==? 11'bx_001_1100011;
         $is_blt = $dec_bits ==? 11'bx_100_1100011;
         $is_bge = $dec_bits ==? 11'bx_101_1100011;
         $is_bltu = $dec_bits ==? 11'bx_110_1100011;
         $is_bgeu = $dec_bits ==? 11'bx_111_1100011;
         //Arithemetic - R
         $is_add = $dec_bits ==? 12'b0_0_000_0110011;
         $is_sub = $dec_bits ==? 12'b1_0_000_0110011;
         $is_sll = $dec_bits ==? 12'b0_0_001_0110011;
         $is_slt = $dec_bits ==? 12'b0_0_010_0110011;
         $is_sltu = $dec_bits ==? 12'b0_0_011_0110011;
         $is_xor = $dec_bits ==? 12'b0_0_100_0110011;
         $is_srl = $dec_bits ==? 12'b0_0_101_0110011;
         $is_sra = $dec_bits ==? 12'b1_0_101_0110011;
         $is_or = $dec_bits ==? 12'b0_0_110_0110011;
         $is_and = $dec_bits ==? 12'b0_0_111_0110011;
         //Arithmetic - I
         $is_addi = $dec_bits ==? 11'bx_000_0010011;
         $is_slti = $dec_bits ==? 11'bx_010_0010011;
         $is_sltiu = $dec_bits ==? 11'bx_011_0010011;
         $is_xori = $dec_bits ==? 11'bx_100_0010011;
         $is_ori = $dec_bits ==? 11'bx_110_0010011;
         $is_andi = $dec_bits ==? 11'bx_111_0010011;
         $is_slli = $dec_bits ==? 12'b0_0_001_0010011;
         $is_srli = $dec_bits ==? 12'b0_0_101_0010011;
         $is_srai = $dec_bits ==? 12'b1_0_101_0010011;
         //RV32M ops
         $is_mult = $dec_bits ==? 12'b0_1_000_0110011;
         $is_mulh = $dec_bits ==? 12'b0_1_001_0110011;
         $is_mulhu = $dec_bits ==? 12'b0_1_011_0110011;
         $is_mulhsu = $dec_bits ==? 12'b0_1_010_0110011;
         $is_div = $dec_bits ==? 12'b0_1_100_0110011;
         $is_divu = $dec_bits ==? 12'b0_1_101_0110011;
         $is_rem = $dec_bits ==? 12'b0_1_110_0110011;
         $is_remu = $dec_bits ==? 12'b0_1_111_0110011;
         $is_mulw = $dec_bits ==? 12'b0_1_000_0111011;
         $is_divw = $dec_bits ==? 12'b0_1_100_0111011;
         $is_divuw = $dec_bits ==? 12'b0_1_101_0111011;
         $is_remw = $dec_bits ==? 12'b0_1_110_0111011;
         $is_remuw = $dec_bits ==? 12'b0_1_111_0111011;
            //operand signdedness
         $m_rs1_signed = (!$funct3[0]) || ($funct3[2:1] == 2'b00);
         $m_rs2_signed = ($funct3[2:1] == 2'b00) || ($funct3[2] && !$funct3[0]);
         $m_want_high = ($funct3[2:1] == 2'b01) || ($funct3 == 3'b001);
         $m_want_rem = ($funct3[2:1] == 2'b11);
         //Memory
         $is_lw = {$funct3, $opcode} ==? 10'b010_0000011;
         $is_lb = {$funct3, $opcode} ==? 10'b000_0000011;
         $is_lh = {$funct3, $opcode} ==? 10'b001_0000011;
         $is_lbu = {$funct3, $opcode} ==? 10'b100_0000011;
         $is_lhu = {$funct3, $opcode} ==? 10'b101_0000011;
         $is_sw = {$funct3, $opcode} ==? 10'b010_0100011;
         $is_sb = {$funct3, $opcode} ==? 10'b000_0100011;
         $is_sh = {$funct3, $opcode} ==? 10'b001_0100011;
         // opcode only decodes
         $is_lui    = $opcode ==? 7'b0110111;
         $is_auipc  = $opcode ==? 7'b0010111;
         $is_jal    = $opcode ==? 7'b1101111;
         $is_jalr   = $opcode ==? 7'b1100111;
         $is_branch = $opcode ==? 7'b1100011;
         $is_load   = $opcode ==? 7'b0000011;
         $is_store  = $opcode ==? 7'b0100011;
         $is_opimm  = $opcode ==? 7'b0010011;
         $is_op     = $opcode ==? 7'b0110011;
         $is_fence  = $opcode ==? 7'b0001111;
         $is_system = $opcode ==? 7'b1110011;
         //zicsr instruction decode
         $is_csrrw = $is_system && ($funct3 == 3'b001);
         $is_csrrs = $is_system && ($funct3 == 3'b010);
         $is_csrrc = $is_system && ($funct3 == 3'b011);
         $is_csrrwi = $is_system && ($funct3 == 3'b101);
         $is_csrrsi = $is_system && ($funct3 == 3'b110);
         $is_csrrci = $is_system && ($funct3 == 3'b111);
         $csr_addr[11:0] = $instr[31:20]; //unsigned as opposed to imm
         $csr_uimm[31:0] = {27'b0, $instr[19:15]};
         //write suppression (no valid needed, valid depends on trap depends on illegal_instr
         $csr_src_zero = $is_csr_imm ? ($instr[19:15] == 5'b0) : ($rs1 == 5'b0);
         $csr_wr_req = $is_csr && !(($is_csrrs || $is_csrrc || $is_csrrsi || $is_csrrci) && $csr_src_zero);
         $csr_addr_valid = ($csr_addr == 12'h340) || ($csr_addr == 12'h305)
                           || ($csr_addr == 12'h341) || ($csr_addr == 12'h342)
                           || ($csr_addr == 12'hB00) || ($csr_addr == 12'hB02)
                           || ($csr_addr == 12'h343) || ($csr_addr == 12'h300)
                           || ($csr_addr == 12'h304) || ($csr_addr == 12'h344) //mie, mip: mandatory M-mode, read-only zero (no interrupt sources)
                           || ($csr_addr == 12'h310) || ($csr_addr == 12'h301)
                           || ($csr_addr == 12'hF11) || ($csr_addr == 12'hF12)
                           || ($csr_addr == 12'hB80) || ($csr_addr == 12'hB82)
                           || ($csr_addr == 12'hF13) || ($csr_addr == 12'hF14)
                           || ($csr_addr == 12'hF15) // >=3 excludes necessary regs (mcycle etc)
                           || (($csr_addr[11:5] == 7'b1011000) && ($csr_addr[4:0] >= 5'd3)) //mhpmcounter3-31
                           || (($csr_addr[11:5] == 7'b1011100) && ($csr_addr[4:0] >= 5'd3)) //mhpmcounterh3–31
                           || (($csr_addr[11:5] == 7'b0011001) && ($csr_addr[4:0] >= 5'd3)); //mhpmevent3–31
         //instruction formats, used mainly for gating validity
         $is_i_instr = $is_load || $is_opimm || $is_jalr;
         $is_s_instr = $is_store;
         $is_b_instr = $is_branch;
         $is_u_instr = $is_lui || $is_auipc;
         $is_j_instr = $is_jal;
         $is_r_instr = $is_op;
         $is_m_instr = $is_op && ($funct7 = 7'b0000001);
         $is_mul_instr = ($is_m_instr && !$funct3[2]);
         $is_div_instr = ($is_m_instr && $funct3[2]);
         $is_csr_imm = $is_csrrwi || $is_csrrsi || $is_csrrci;
         $is_csr = $is_csrrw || $is_csrrs || $is_csrrc || $is_csr_imm;
         //immediate mux
         $imm[31:0] = $is_i_instr ? { {21{$instr[31]}}, $instr[30:20]}:
                      $is_s_instr ? { {21{$instr[31]}}, $instr[30:25], $instr[11:7]}:
                      $is_b_instr ? { {20{$instr[31]}}, $instr[7], $instr[30:25], $instr[11:8], 1'b0}:
                      $is_u_instr ? {$instr[31:12], 12'b0}:
                      $is_j_instr ? { {12{$instr[31]}}, $instr[19:12], $instr[20], $instr[30:21], 1'b0}:
                      32'b0;
         // valid fields
         $funct7_valid = ({$funct7[6], $funct7[4:1]} == 5'b0);
         $rs1_valid = $is_r_instr || $is_i_instr || $is_s_instr || $is_b_instr || ($is_csr && !$is_csr_imm);
         $rs2_valid = $is_r_instr || $is_s_instr || $is_b_instr;
         $rd_valid = ($is_r_instr || $is_i_instr || $is_u_instr || $is_j_instr || $is_csr) && $rd != 5'b0;
         // SYSTEM sub-decode
         $is_ecall  = $instr == 32'h00000073;
         $is_ebreak = $instr == 32'h00100073;
         $is_mret   = $instr == 32'h30200073;
         $is_wfi = $instr == 32'h10500073;
         //branch target address
         $br_target_pc[31:0] = $pc + $imm;

         // Register File
         // Write port control (sourced from the WB stage)
         $rf_wr_en = >>3$rd_valid && >>3$retires;
         $rf_wr_index[4:0] = >>3$rd;
         // Read port control (combinational, this stage)
         $src1_value[31:0] = /rf[$rs1]$value;
         $src2_value[31:0] = /rf[$rs2]$value;
         // The array itself
         /rf[31:0]
            $my_wr_en = |cpu$rf_wr_en && (|cpu$rf_wr_index == #rf);
            $value[31:0] = |cpu$reset ? 32'b0 :
                           $my_wr_en ? |cpu>>3$rf_wr_data:
                           $RETAIN;

      @2 //ALU
         //Forwarding Control Signals
           //Path to EX/MEM
         $rs1_fwd_mem = $rs1_valid && >>1$retires && >>1$rd_valid && (>>1$rd == $rs1);
         $rs2_fwd_mem = $rs2_valid && >>1$retires && >>1$rd_valid && (>>1$rd == $rs2);
           //Path to MEM/WB
         $rs1_fwd_wb = $rs1_valid && >>2$retires && >>2$rd_valid && (>>2$rd == $rs1);
         $rs2_fwd_wb = $rs2_valid && >>2$retires && >>2$rd_valid && (>>2$rd == $rs2);
         //Forwarding Data Logic
           //EX/MEM, only load cases
         $mem_fwd_value[31:0] = (>>1$is_lw || >>1$is_lh || >>1$is_lhu || >>1$is_lb || >>1$is_lbu) ? >>1$ld_data : >>1$result;
           //MEM/WB rf_wr_data already gated by load condition
         $wb_fwd_value[31:0] = >>2$rf_wr_data;
         //Control Logic
         $src1_value_fwd[31:0] = $rs1_fwd_mem ? $mem_fwd_value:
                           $rs1_fwd_wb ? $wb_fwd_value:
                           $src1_value;
         $src2_value_fwd[31:0] = $rs2_fwd_mem ? $mem_fwd_value:
                           $rs2_fwd_wb ? $wb_fwd_value:
                           $src2_value;

         //CSR signals
           //previous cycle values to reference
         $mscratch_old[31:0] = >>1$mscratch;
         $mcycle_old[31:0] = >>1$mcycle;
         $mcycleh_old[31:0] = >>1$mcycleh;
         $minstret_old[31:0] = >>1$minstret;
         $minstreth_old[31:0] = >>1$minstreth;
         $mtvec_old[31:0] = >>1$mtvec;
         $mepc_old[31:0] = >>1$mepc;
         $mcause_old[31:0] = >>1$mcause;
         $mtval_old[31:0] = >>1$mtval;
         $mstatus_mpie_old = >>1$mstatus_mpie;
         $mstatus_mie_old = >>1$mstatus_mie;
           //mstatus_value for an M mode only processor only has 2 variable flops
         $mstatus_value[31:0] = {19'b0, 2'b11, 3'b0, $mstatus_mpie_old, 3'b0, $mstatus_mie_old, 3'b0};
         $trap_target_pc[31:0] = $mtvec_old;
         $mret_target_pc[31:0] = $mepc_old;
           //misa register fields, editable for future extension
         $misa_mxl[1:0] = 2'b01; //rv32
         $misa_extensions[25:0] = 26'h100; //I mode
         $misa_val[31:0] = {$misa_mxl, 4'b0, $misa_extensions};
           //read-mod-write muxes
         $csr_read_data[31:0] = ($csr_addr == 12'h300) ? $mstatus_value:
                                ($csr_addr == 12'h340) ? $mscratch_old:
                                ($csr_addr == 12'h301) ? $misa_val:
                                ($csr_addr == 12'h305) ? $mtvec_old:
                                ($csr_addr == 12'h341) ? $mepc_old:
                                ($csr_addr == 12'h342) ? $mcause_old:
                                ($csr_addr == 12'h343) ? $mtval_old:
                                ($csr_addr == 12'hB00) ? $mcycle_old:
                                ($csr_addr == 12'hB02) ? $minstret_old:
                                ($csr_addr == 12'hB80) ? $mcycleh_old:
                                ($csr_addr == 12'hB82) ? $minstreth_old:
                                32'b0; //more CSRs go here, also covers mstatush and all four 0xF1x regs
         $csr_src[31:0] = $is_csr_imm ? $csr_uimm : $src1_value_fwd;
         $csr_new_value[31:0] = ($is_csrrw || $is_csrrwi) ? $csr_src:
                              ($is_csrrs || $is_csrrsi) ? $csr_read_data | $csr_src:
                              ($is_csrrc || $is_csrrci) ? $csr_read_data & ~$csr_src:
                              32'b0;
         $csr_wr_en = $csr_wr_req && $retires;
           //trap payload and entry, moves complexity from next block
         $exception_cause[31:0] = $valid_trap ? $trap_cause:
                                  ($valid_misaligned_id || $valid_misaligned_ex) ? 32'd0:
                                  $valid_misaligned_mem ? ($is_store ? 32'd6 : 32'd4):
                                  32'hFFFFFFFF;
         $exception_tvalue[31:0] = $valid_trap ? ($is_ebreak ? $pc : 32'b0): //breakpoint reports the faulting address; ecall and illegal-instr report 0
                                   $valid_misaligned_id ? $br_target_pc:
                                   $valid_misaligned_ex ? ($is_jalr ? $jalr_target_pc : $br_target_pc):
                                   $valid_misaligned_mem ? $addr:
                                   32'hFFFFFFFF;
           //next state flops
             //write and carry signals
         $mcycle_wr = $csr_wr_en && $csr_addr == 12'hB00;
         $mcycleh_wr = $csr_wr_en && $csr_addr == 12'hB80;
         $minstret_wr = $csr_wr_en && $csr_addr == 12'hB02;
         $minstreth_wr = $csr_wr_en && $csr_addr == 12'hB82;
         $mcycle_carry = !$mcycle_wr && ($mcycle_old == 32'hFFFFFFFF);
         $minstret_carry = $retires && !$minstret_wr && ($minstret_old == 32'hFFFFFFFF);
             //actual flops
         $mscratch[31:0] = $reset ? 32'b0:  //plain storage: hold unless written
                           ($csr_wr_en && $csr_addr == 12'h340) ? $csr_new_value : $mscratch_old;
         $mcycle[31:0] = $reset ? 32'b0:    //background update, counts unless there is an explicit write
                         $mcycle_wr ? $csr_new_value : ($mcycle_old + 32'b1);
         $mcycleh[31:0] = $reset ? 32'b0: //upper regs for the 64 bit counters mcycleh and minstreth
                           $mcycleh_wr ? $csr_new_value:
                           $mcycleh_old + {31'b0, $mcycle_carry};
         $minstret[31:0] = $reset ? 32'b0:  //counts retirements not cycles, only adds one if valid and not explicit write
                           $minstret_wr ? $csr_new_value: $minstret_old + {31'b0, $retires};
         $minstreth[31:0] = $reset ? 32'b0:
                            $minstreth_wr ? $csr_new_value:
                            $minstreth_old + {31'b0, $minstret_carry};
         $mtvec[31:0] = $reset ? 32'b0:
                        ($csr_wr_en && ($csr_addr == 12'h305)) ? {$csr_new_value[31:2], 2'b00}: //mask to set MODE to direct
                        $mtvec_old;
         $mepc[31:0] = $reset ? 32'b0:
                       $take_trap ? $pc:
                       ($csr_wr_en && ($csr_addr == 12'h341)) ? {$csr_new_value[31:2], 2'b00}: //masks low bits to align, will change with C extension
                       $mepc_old;
         $mcause[31:0] = $reset ? 32'b0: //32b sig to match RISCOF test result over spec matching
                         $take_trap ? $exception_cause:
                         ($csr_wr_en && ($csr_addr == 12'h342)) ? $csr_new_value:
                         $mcause_old;
         $mtval[31:0] = $reset ? 32'b0:
                        $take_trap ? $exception_tvalue:
                        $csr_wr_en && ($csr_addr == 12'h343) ? $csr_new_value: //mutually exclusive w above
                        $mtval_old;
         $mstatus_mie = $reset ? 1'b0: //interrupts currently enabled
                        $take_trap ? 1'b0:
                        $valid_mret ? $mstatus_mpie_old:
                        ($csr_wr_en && ($csr_addr == 12'h300)) ? $csr_new_value[3] : $mstatus_mie_old;
         $mstatus_mpie = $reset ? 1'b0: //interrupts enabled before trap
                         $take_trap ? $mstatus_mie_old:
                         $valid_mret ? 1'b1:
                         ($csr_wr_en && ($csr_addr == 12'h300)) ? $csr_new_value[7] : $mstatus_mpie_old;

         //Branch Logic
         $src2_or_imm_fwd[31:0] = $is_r_instr ? $src2_value_fwd : $imm;
         $taken_br = $is_b_instr && $is_beq ? $src1_value_fwd == $src2_value_fwd:
                     $is_b_instr && $is_bne ? $src1_value_fwd != $src2_value_fwd:
                     $is_b_instr && $is_blt ? ($src1_value_fwd < $src2_value_fwd) ^ ($src1_value_fwd[31] != $src2_value_fwd[31]):
                     $is_b_instr && $is_bge ? ($src1_value_fwd >= $src2_value_fwd) ^ ($src1_value_fwd[31] != $src2_value_fwd[31]):
                     $is_b_instr && $is_bltu ? $src1_value_fwd < $src2_value_fwd:
                     $is_b_instr && $is_bgeu ? $src1_value_fwd >= $src2_value_fwd:
                     1'b0;
           //misprediction logic
         $mispredicted = !($is_jal || $is_jalr || $is_mret) //these instructions self correct earlier in the pipeline
                         && (($taken_br != $pred_taken_f) || ($taken_br && $pred_taken_f && ($br_target_pc != $br_predicted_pc_f)));
         $valid_mispredicted = $valid && $mispredicted;
         $misaligned_ex = ($taken_br && $br_target_pc[1:0] != 2'b00) || ($is_jalr && $jalr_target_pc[1:0] != 2'b00);
         $valid_misaligned_ex = $valid && $misaligned_ex;
         $mem_size[1:0] = $funct3[1:0];
         $addr_align_mask[1:0] = $mem_size == 2'b00 ? 2'b00:
                            $mem_size == 2'b01 ? 2'b01:
                            2'b11;
         $misaligned_st = $is_store && (($addr[1:0] & $addr_align_mask) != 2'b00);
         $misaligned_ld = $is_load && (($addr[1:0] & $addr_align_mask) != 2'b00);
         $misaligned_mem = $misaligned_ld || $misaligned_st;
         $valid_misaligned_mem = $valid && $misaligned_mem;
         $take_trap = $valid_trap || $valid_misaligned_id || $valid_misaligned_ex || $valid_misaligned_mem;
         $retires = $valid && !$take_trap;

         //ALU Logic
         $result[31:0] = ($is_add || $is_addi) ? $src1_value_fwd + $src2_or_imm_fwd:
                         ($is_slti || $is_slt) ? {31'b0, ($src1_value_fwd < $src2_or_imm_fwd) ^ ($src1_value_fwd[31] != $src2_or_imm_fwd[31])}:
                         ($is_sltiu || $is_sltu) ? {31'b0, ($src1_value_fwd < $src2_or_imm_fwd)}:
                         ($is_xori || $is_xor) ? $src1_value_fwd ^ $src2_or_imm_fwd:
                         ($is_ori || $is_or) ? $src1_value_fwd | $src2_or_imm_fwd:
                         ($is_andi || $is_and) ? $src1_value_fwd & $src2_or_imm_fwd:
                         ($is_slli || $is_sll) ? $src1_value_fwd << $src2_or_imm_fwd[4:0]:
                         ($is_srli || $is_srl) ? $src1_value_fwd >> $src2_or_imm_fwd[4:0]:
                         //bit flip hack to sign extend without $signed from SV
                         ($is_srai || $is_sra) ? ($src1_value_fwd[31] ? ~(~$src1_value_fwd >> $src2_or_imm_fwd[4:0]) : $src1_value_fwd >> $src2_or_imm_fwd[4:0]):
                         $is_sub ? $src1_value_fwd - $src2_value_fwd:
                         $is_lui ? $imm:
                         $is_auipc ? $pc + $imm:
                         ($is_jal || $is_jalr) ? ($pc + 32'b100):
                         $is_csr ? $csr_read_data:
                         32'b0;
         $addr[31:0] = $src1_value_fwd + $imm;
         $jalr_target_pc[31:0] =  ($src1_value_fwd + $imm) & ~32'b1;

      @3 //MEM
         //Data Memory
         $dmem_wr_en = ($is_sw || $is_sh || $is_sb) && $retires;
         $dmem_index[18:0] = $addr[20:2];  //19b: covers all 524288 words of the 2MiB range
         $dmem_wr_data[31:0] = $funct3 == 3'b010 ? $src2_value_fwd:
                               $funct3 == 3'b001 ? $addr[1] ? {$src2_value_fwd[15:0], $dmem_rd_data[15:0]}:
                                                              {$dmem_rd_data[31:16], $src2_value_fwd[15:0]}:
                               $funct3 == 3'b000 ? ($addr[1:0] == 2'b00 ? {$dmem_rd_data[31:8], $src2_value_fwd[7:0]}:
                                                $addr[1:0] == 2'b01 ? {$dmem_rd_data[31:16], $src2_value_fwd[7:0], $dmem_rd_data[7:0]}:
                                                $addr[1:0] == 2'b10 ? {$dmem_rd_data[31:24], $src2_value_fwd[7:0], $dmem_rd_data[15:0]}:
                                                {$src2_value_fwd[7:0], $dmem_rd_data[23:0]}) :
                               32'b0; //dmem_wr_en low guarenteed so doesn't matter
         \SV_plus
            localparam DMEM_WORDS = 524288;
            logic [31:0] dmem_array [0:DMEM_WORDS-1];
            always_ff @(posedge clk) begin
               if ($dmem_wr_en) begin
                  dmem_array[$dmem_index] <= $dmem_wr_data;
               end
            end
            assign $$dmem_rd_data[31:0] = dmem_array[$dmem_index];

         $ld_data[31:0] = $funct3 == 3'b001 ? ($addr[1] ? { {16{$dmem_rd_data[31]}}, $dmem_rd_data[31:16]}:
                                                       { {16{$dmem_rd_data[15]}}, $dmem_rd_data[15:0]}) :
                          $funct3 == 3'b101 ? ($addr[1] ? {16'b0, $dmem_rd_data[31:16]}:
                                                       {16'b0, $dmem_rd_data[15:0]}) :
                          $funct3 == 3'b000 ? ($addr[1:0] == 2'b00 ? { {24{$dmem_rd_data[7]}}, $dmem_rd_data[7:0]}:
                                            $addr[1:0] == 2'b01 ? { {24{$dmem_rd_data[15]}}, $dmem_rd_data[15:8]}:
                                            $addr[1:0] == 2'b10 ? { {24{$dmem_rd_data[23]}}, $dmem_rd_data[23:16]}:
                                            { {24{$dmem_rd_data[31]}}, $dmem_rd_data[31:24]}) :
                          $funct3 == 3'b100 ? ($addr[1:0] == 2'b00 ? {24'b0, $dmem_rd_data[7:0]}:
                                            $addr[1:0] == 2'b01 ? {24'b0, $dmem_rd_data[15:8]}:
                                            $addr[1:0] == 2'b10 ? {24'b0, $dmem_rd_data[23:16]}:
                                            {24'b0, $dmem_rd_data[31:24]}) :
                          $dmem_rd_data; //saves gates by aliasing funct3 instead of is_*, order lh, lhu, lb, lbu, lw
      @4 //WB
         $rf_wr_data[31:0] = ($is_lw || $is_lh || $is_lhu || $is_lb || $is_lbu) ? $ld_data:
                             $result;
\SV
   endmodule
