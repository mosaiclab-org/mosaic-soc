// Copyright 2026 MOSAIC-SoC contributors
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// mosaic_gpu: a small integer SIMT core. docs/gpu.md is the reference.
//
// `Warps` warps of `Lanes` lanes run RV32I with Zmmul, and Vortex's TMC,
// WSPAWN, SPLIT, JOIN, BAR and PRED. One instruction is in flight in the whole
// core and all memory traffic, instructions and data, goes through one OBI
// master, one lane at a time. That is the baseline that each later method is
// measured against, not a fast design.
//
// Register port (OBI, never an error):
//   0x00 CTRL    W  [0] start (ignored while busy)  [1] stop
//   0x04 STATUS  R  [0] busy  [1] done  [2] fault  [7:4] cause (gpu_pkg::fault_e)
//                W  1 to [1] or [2] clears done, fault and cause
//   0x08 PC      RW address of the kernel's first instruction
//   0x0C ARG     RW what the kernel reads in CSR mscratch
//   0x10 CYCLES  R  cycles of the last kernel, or so far
//   0x14 INSTRS  R  instructions retired
//   0x18 LANES   R  lanes active, summed over those instructions
//   0x1C CONFIG  R  [7:0] warps  [15:8] lanes
//   0x20 FAULTPC R  address of the instruction that faulted
//
// irq_o is done or fault: a level, until firmware clears them.

module mosaic_gpu
  import gpu_pkg::*;
#(
    parameter int unsigned Warps = 2,
    parameter int unsigned Lanes = 2
) (
    input  logic               clk_i,
    input  logic               rst_ni,
    input  obi_pkg::obi_req_t  slave_req_i,
    output obi_pkg::obi_resp_t slave_resp_o,
    output obi_pkg::obi_req_t  master_req_o,
    input  obi_pkg::obi_resp_t master_resp_i,
    output logic               irq_o
);

  localparam int unsigned WidW = (Warps > 1) ? $clog2(Warps) : 1;
  localparam int unsigned LidW = (Lanes > 1) ? $clog2(Lanes) : 1;
  localparam int unsigned Barriers = 4;

  if (!(Warps inside {1, 2, 4}) || !(Lanes inside {1, 2, 4})) begin : gen_bad_size
    $error("mosaic_gpu: Warps and Lanes must each be 1, 2 or 4");
  end

  typedef enum logic [2:0] {
    StIdle, StPick, StFetch, StFetchWait, StRead, StExec, StMem, StMemWait
  } state_e;

  state_e state_q, state_d;

  // -------------------------------------------------------------------------
  // Registers
  // -------------------------------------------------------------------------
  logic        done_q, stop_q, rvalid_q;
  fault_e      cause_q, fault;
  logic [31:0] entry_q, arg_q, cycles_q, instrs_q, lanes_q, fault_pc_q, rdata_q;
  logic        busy, wr, start, finish, retire;

  assign busy  = state_q != StIdle;
  assign wr    = slave_req_i.req && slave_req_i.we;
  assign start = wr && slave_req_i.addr[5:2] == 4'h0 && slave_req_i.be == 4'hf &&
                 slave_req_i.wdata[0] && !busy;
  assign irq_o = done_q || cause_q != FaultNone;

  assign slave_resp_o.gnt    = 1'b1;
  assign slave_resp_o.rvalid = rvalid_q;
  assign slave_resp_o.rdata  = rdata_q;

  // -------------------------------------------------------------------------
  // The instruction in flight
  // -------------------------------------------------------------------------
  logic [WidW-1:0]        wid_q, sched_wid;
  logic [31:0]            pc_q, instr_q, sched_pc, next_pc;
  logic [Lanes-1:0]       tmask_q, sched_tmask, next_tmask;
  logic [Warps-1:0]       live;
  logic                   sched_ready, sched_stuck;
  logic [LidW-1:0]        lane_q, lane_first, lane_next;
  logic                   lane_more;
  logic [Lanes-1:0][31:0] rs1, rs2, alu, wb;
  logic [Lanes-1:0][31:0] addr_q;  // load and store addresses
  logic [Lanes-1:0]       taken;

  logic [6:0] opcode, funct7;
  logic [2:0] funct3;
  logic [4:0] rd, rs1_a, rs2_a;
  assign {funct7, rs2_a, rs1_a, funct3, rd, opcode} = instr_q;

  logic [31:0] imm_i, imm_s, imm_b, imm_u, imm_j;
  assign imm_i = {{20{instr_q[31]}}, instr_q[31:20]};
  assign imm_s = {{20{instr_q[31]}}, instr_q[31:25], instr_q[11:7]};
  assign imm_b = {{20{instr_q[31]}}, instr_q[7], instr_q[30:25], instr_q[11:8], 1'b0};
  assign imm_u = {instr_q[31:12], 12'b0};
  assign imm_j = {{12{instr_q[31]}}, instr_q[19:12], instr_q[20], instr_q[30:21], 1'b0};

  logic is_mem, is_mul;
  assign is_mem = opcode inside {OpLoad, OpStore};
  assign is_mul = opcode == OpReg && funct7 == 7'h01;

  // A value that must be the same in every lane is read from the highest
  // active lane, as Vortex does.
  logic [31:0] rs1_u, rs2_u;
  logic        taken_u;
  always_comb begin
    rs1_u   = rs1[0];
    rs2_u   = rs2[0];
    taken_u = taken[0];
    for (int l = 0; l < Lanes; l++) begin
      if (tmask_q[l]) begin
        rs1_u   = rs1[l];
        rs2_u   = rs2[l];
        taken_u = taken[l];
      end
    end
  end

  // -------------------------------------------------------------------------
  // Lanes
  // -------------------------------------------------------------------------
  logic [31:0] csr;
  logic        csr_known;
  always_comb begin
    csr_known = 1'b1;
    unique case (instr_q[31:20])
      CsrMscratch:      csr = arg_q;
      CsrThreadId:      csr = '0;  // per lane, below
      CsrWarpId:        csr = 32'(wid_q);
      CsrCoreId:        csr = '0;
      CsrActiveWarps:   csr = 32'(live);
      CsrActiveThreads: csr = 32'(tmask_q);
      CsrNumThreads:    csr = Lanes;
      CsrNumWarps:      csr = Warps;
      CsrNumCores:      csr = 32'd1;
      default: begin
        csr       = '0;
        csr_known = 1'b0;
      end
    endcase
  end

  logic [31:0] split_ptr;
  for (genvar l = 0; l < Lanes; l++) begin : gen_lane
    logic [31:0] b;
    logic        plain_add;
    assign plain_add = is_mem || opcode == OpJalr;
    always_comb begin
      unique case (opcode)
        OpLoad, OpJalr, OpImm: b = imm_i;
        OpStore:               b = imm_s;
        default:               b = rs2[l];
      endcase
    end
    gpu_lane i_lane (
        .a_i     (rs1[l]),
        .b_i     (b),
        .funct3_i(plain_add ? 3'd0 : funct3),
        .alt_i   (funct7[5] && (opcode == OpReg || (opcode == OpImm && funct3 == 3'd5))),
        .mul_i   (is_mul),
        .result_o(alu[l]),
        .taken_o (taken[l])
    );

    // Load data, shifted down and extended.
    logic [31:0] raw;
    assign raw = master_resp_i.rdata >> {addr_q[l][1:0], 3'b0};
    always_comb begin
      unique case (opcode)
        OpLui:          wb[l] = imm_u;
        OpAuipc:        wb[l] = pc_q + imm_u;
        OpJal, OpJalr:  wb[l] = pc_q + 32'd4;
        OpSystem:       wb[l] = (instr_q[31:20] == CsrThreadId) ? 32'(l) : csr;
        OpCustom:       wb[l] = split_ptr;
        OpLoad: begin
          unique case (funct3)
            3'd0:    wb[l] = {{24{raw[7]}}, raw[7:0]};
            3'd1:    wb[l] = {{16{raw[15]}}, raw[15:0]};
            3'd4:    wb[l] = {24'b0, raw[7:0]};
            3'd5:    wb[l] = {16'b0, raw[15:0]};
            default: wb[l] = raw;
          endcase
        end
        default:        wb[l] = alu[l];
      endcase
    end
  end

  // -------------------------------------------------------------------------
  // Warp and lane control
  // -------------------------------------------------------------------------
  logic             exec, ctl, split, join_v, bar;
  logic [Lanes-1:0] cond, div_tmask;
  logic [31:0]      div_pc;
  logic             div_error;
  logic [Warps-1:0] spawn;

  assign exec   = state_q == StExec;
  assign ctl    = opcode == OpCustom && funct7 == '0;
  assign split  = ctl && funct3 == CtlSplit;
  assign join_v = ctl && funct3 == CtlJoin;
  assign bar    = ctl && funct3 == CtlBar;

  always_comb begin
    // The x1 form of SPLIT (in rs2) and PRED (in rd) negates the condition.
    for (int l = 0; l < Lanes; l++) begin
      cond[l] = rs1[l][0] ^ ((funct3 == CtlPred) ? rd[0] : rs2_a[0]);
    end
    for (int w = 0; w < Warps; w++) begin
      spawn[w] = ctl && funct3 == CtlWspawn && 32'(w) < rs1_u && WidW'(w) != wid_q;
    end
  end

  gpu_divergence #(
      .Warps(Warps),
      .Lanes(Lanes)
  ) i_divergence (
      .clk_i,
      .rst_ni,
      .clear_i   (start),
      .wid_i     (wid_q),
      .tmask_i   (tmask_q),
      .next_pc_i (pc_q + 32'd4),
      .split_i   (exec && split),
      .cond_i    (cond),
      .join_i    (exec && join_v),
      .join_ptr_i(rs1_u),
      .ptr_o     (split_ptr),
      .tmask_o   (div_tmask),
      .pc_o      (div_pc),
      .error_o   (div_error)
  );

  gpu_warp_sched #(
      .Warps   (Warps),
      .Lanes   (Lanes),
      .Barriers(Barriers)
  ) i_sched (
      .clk_i,
      .rst_ni,
      .start_i    (start),
      .kill_i     (finish),
      .start_pc_i (entry_q),
      .ready_o    (sched_ready),
      .stuck_o    (sched_stuck),
      .wid_o      (sched_wid),
      .pc_o       (sched_pc),
      .tmask_o    (sched_tmask),
      .live_o     (live),
      .pick_i     (state_q == StPick && sched_ready),
      .retire_i   (retire),
      .wid_i      (wid_q),
      .pc_i       (next_pc),
      .tmask_i    (next_tmask),
      .spawn_i    (spawn),
      .spawn_pc_i (rs2_u),
      .bar_i      (bar),
      .bar_id_i   (rs1_u[$clog2(Barriers)-1:0]),
      .bar_count_i(rs2_u)
  );

  always_comb begin
    next_pc    = pc_q + 32'd4;
    next_tmask = tmask_q;
    unique case (opcode)
      OpJal:    next_pc = pc_q + imm_j;
      OpJalr:   next_pc = (rs1_u + imm_i) & ~32'd1;
      OpBranch: if (taken_u) next_pc = pc_q + imm_b;
      OpCustom: begin
        if (split || join_v) begin
          next_pc    = div_pc;
          next_tmask = div_tmask;
        end else if (funct3 == CtlTmc) begin
          next_tmask = rs1_u[Lanes-1:0];
        end else if (funct3 == CtlPred) begin
          next_tmask = ((tmask_q & cond) != '0) ? tmask_q & cond : rs2_u[Lanes-1:0];
        end
      end
      default: ;
    endcase
  end

  // -------------------------------------------------------------------------
  // Faults. Decided in StExec, before the instruction has any effect.
  // -------------------------------------------------------------------------
  logic legal, misaligned;
  always_comb begin
    unique case (opcode)
      OpLui, OpAuipc, OpJal, OpFence: legal = 1'b1;
      OpJalr:   legal = funct3 == 3'd0;
      OpBranch: legal = funct3[2:1] != 2'b01;
      OpLoad:   legal = funct3 inside {3'd0, 3'd1, 3'd2, 3'd4, 3'd5};
      OpStore:  legal = funct3 inside {3'd0, 3'd1, 3'd2};
      OpImm:    legal = (funct3 == 3'd1) ? funct7 == 7'h00 :
                        (funct3 == 3'd5) ? funct7 inside {7'h00, 7'h20} : 1'b1;
      OpReg:    legal = funct7 == 7'h00 || (funct7 == 7'h20 && funct3 inside {3'd0, 3'd5}) ||
                        (funct7 == 7'h01 && !funct3[2]);
      // CSR reads only: CSRRS, CSRRC and their immediate forms, with x0 or 0.
      OpSystem: legal = funct3[1] && rs1_a == '0 && csr_known;
      OpCustom: legal = ctl && funct3 <= CtlPred;
      default:  legal = 1'b0;
    endcase

    misaligned = 1'b0;
    if (is_mem) begin
      for (int l = 0; l < Lanes; l++) begin
        if (tmask_q[l] && ((funct3[1:0] == 2'd1 && alu[l][0]) ||
                           (funct3[1:0] == 2'd2 && alu[l][1:0] != '0))) misaligned = 1'b1;
      end
    end

    fault = FaultNone;
    if (state_q == StPick && sched_stuck) begin
      fault = FaultBarrier;
    end else if (exec) begin
      if (!legal) fault = FaultIllegal;
      else if (misaligned || next_pc[1:0] != '0) fault = FaultMisaligned;
      else if (opcode == OpBranch && (tmask_q & (taken ^ {Lanes{taken_u}})) != '0)
        fault = FaultBranch;
      else if (bar && rs1_u >= Barriers) fault = FaultBarrier;
      else if ((spawn & live) != '0) fault = FaultSpawn;
      else if (div_error) fault = FaultStack;
    end
  end

  // -------------------------------------------------------------------------
  // Sequencing
  // -------------------------------------------------------------------------
  always_comb begin
    lane_first = '0;
    lane_next  = '0;
    lane_more  = 1'b0;
    for (int l = Lanes - 1; l >= 0; l--) begin
      if (tmask_q[l]) lane_first = LidW'(l);
      if (tmask_q[l] && LidW'(l) > lane_q) begin
        lane_next = LidW'(l);
        lane_more = 1'b1;
      end
    end
  end

  always_comb begin
    state_d = state_q;
    finish  = 1'b0;
    retire  = 1'b0;
    unique case (state_q)
      StIdle: if (start) state_d = StPick;
      StPick: begin
        if (stop_q || live == '0 || fault != FaultNone) begin
          finish  = 1'b1;
          state_d = StIdle;
        end else begin
          state_d = StFetch;
        end
      end
      StFetch:     if (master_resp_i.gnt) state_d = StFetchWait;
      StFetchWait: if (master_resp_i.rvalid) state_d = StRead;
      StRead:      state_d = StExec;
      StExec: begin
        if (fault != FaultNone) begin
          finish  = 1'b1;
          state_d = StIdle;
        end else if (is_mem) begin
          state_d = StMem;
        end else begin
          retire  = 1'b1;
          state_d = StPick;
        end
      end
      StMem: if (master_resp_i.gnt) state_d = StMemWait;
      StMemWait: begin
        if (master_resp_i.rvalid) begin
          retire  = !lane_more;
          state_d = lane_more ? StMem : StPick;
        end
      end
    endcase
  end

  // Registers are written as an instruction executes; a load writes each lane
  // as its data arrives.
  logic [Lanes-1:0] rf_we;
  always_comb begin
    rf_we = '0;
    if (rd != '0) begin
      if (opcode == OpLoad) begin
        rf_we[lane_q] = state_q == StMemWait && master_resp_i.rvalid;
      end else if (exec && fault == FaultNone &&
                   (opcode inside {OpLui, OpAuipc, OpJal, OpJalr, OpImm, OpReg, OpSystem} || split)) begin
        rf_we = tmask_q;
      end
    end
  end

  gpu_regfile #(
      .Warps(Warps),
      .Lanes(Lanes)
  ) i_regfile (
      .clk_i,
      .re_i      (state_q == StRead),
      .rwid_i    (wid_q),
      .rs1_i     (rs1_a),
      .rs2_i     (rs2_a),
      .rs1_data_o(rs1),
      .rs2_data_o(rs2),
      .we_i      (rf_we),
      .wwid_i    (wid_q),
      .rd_i      (rd),
      .rd_data_i (wb)
  );

  // -------------------------------------------------------------------------
  // The bus master
  // -------------------------------------------------------------------------
  logic [1:0] offset;
  assign offset = addr_q[lane_q][1:0];

  always_comb begin
    master_req_o = '0;
    if (state_q == StFetch) begin
      master_req_o.req  = 1'b1;
      master_req_o.be   = 4'hf;
      master_req_o.addr = pc_q;
    end else if (state_q == StMem) begin
      master_req_o.req   = 1'b1;
      master_req_o.we    = opcode == OpStore;
      master_req_o.addr  = {addr_q[lane_q][31:2], 2'b00};
      master_req_o.wdata = rs2[lane_q] << {offset, 3'b0};
      unique case (funct3[1:0])
        2'd0:    master_req_o.be = 4'b0001 << offset;
        2'd1:    master_req_o.be = 4'b0011 << offset;
        default: master_req_o.be = 4'b1111;
      endcase
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= StIdle;
      wid_q   <= '0;
      pc_q    <= '0;
      tmask_q <= '0;
      instr_q <= '0;
      lane_q  <= '0;
      addr_q  <= '0;
    end else begin
      state_q <= state_d;
      if (state_q == StPick) begin
        wid_q   <= sched_wid;
        pc_q    <= sched_pc;
        tmask_q <= sched_tmask;
      end
      if (state_q == StFetchWait && master_resp_i.rvalid) instr_q <= master_resp_i.rdata;
      if (exec) begin
        addr_q <= alu;
        lane_q <= lane_first;
      end
      if (state_q == StMemWait && master_resp_i.rvalid) lane_q <= lane_next;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      done_q     <= 1'b0;
      stop_q     <= 1'b0;
      cause_q    <= FaultNone;
      entry_q    <= '0;
      arg_q      <= '0;
      cycles_q   <= '0;
      instrs_q   <= '0;
      lanes_q    <= '0;
      fault_pc_q <= '0;
      rvalid_q   <= 1'b0;
      rdata_q    <= '0;
    end else begin
      rvalid_q <= slave_req_i.req;
      if (slave_req_i.req) begin
        unique case (slave_req_i.addr[5:2])
          4'h1:    rdata_q <= {24'b0, cause_q, 1'b0, cause_q != FaultNone, done_q, busy};
          4'h2:    rdata_q <= entry_q;
          4'h3:    rdata_q <= arg_q;
          4'h4:    rdata_q <= cycles_q;
          4'h5:    rdata_q <= instrs_q;
          4'h6:    rdata_q <= lanes_q;
          4'h7:    rdata_q <= {16'b0, 8'(Lanes), 8'(Warps)};
          4'h8:    rdata_q <= fault_pc_q;
          default: rdata_q <= '0;
        endcase
      end

      if (busy) cycles_q <= cycles_q + 32'd1;
      if (retire) begin
        instrs_q <= instrs_q + 32'd1;
        lanes_q  <= lanes_q + 32'($countones(tmask_q));
      end

      // Word writes only; the kernel's address and argument hold while it runs.
      if (wr && slave_req_i.be == 4'hf) begin
        unique case (slave_req_i.addr[5:2])
          4'h0: if (slave_req_i.wdata[1] && busy) stop_q <= 1'b1;
          4'h1: if (slave_req_i.wdata[2:1] != '0) begin
            done_q  <= 1'b0;
            cause_q <= FaultNone;
          end
          4'h2: if (!busy) entry_q <= slave_req_i.wdata;
          4'h3: if (!busy) arg_q <= slave_req_i.wdata;
          default: ;
        endcase
      end

      if (start) begin
        done_q     <= 1'b0;
        stop_q     <= 1'b0;
        cause_q    <= FaultNone;
        cycles_q   <= '0;
        instrs_q   <= '0;
        lanes_q    <= '0;
        fault_pc_q <= '0;
      end
      if (finish) begin
        done_q  <= fault == FaultNone;
        cause_q <= fault;
        if (fault != FaultNone) fault_pc_q <= exec ? pc_q : sched_pc;
      end
    end
  end

endmodule
