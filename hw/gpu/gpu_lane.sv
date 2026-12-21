// Copyright 2026 MOSAIC-SoC contributors
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// gpu_lane: the integer datapath of one lane. Combinational.
// RV32I arithmetic, the branch comparison, and the four Zmmul multiplies.

module gpu_lane (
    input  logic [31:0] a_i,
    input  logic [31:0] b_i,
    input  logic [ 2:0] funct3_i,
    input  logic        alt_i,     // SUB instead of ADD, SRA instead of SRL
    input  logic        mul_i,     // funct3 selects MUL, MULH, MULHSU, MULHU
    output logic [31:0] result_o,
    // Branch condition for the same funct3 (BEQ, BNE, BLT, BGE, BLTU, BGEU).
    output logic        taken_o
);

  logic eq, lt, ltu;
  assign eq  = a_i == b_i;
  assign lt  = $signed(a_i) < $signed(b_i);
  assign ltu = a_i < b_i;

  logic signed [32:0] ma, mb;
  logic signed [63:0] prod;
  assign ma   = {(funct3_i != 3'd3) & a_i[31], a_i};
  assign mb   = {(funct3_i == 3'd1) & b_i[31], b_i};
  assign prod = ma * mb;

  always_comb begin
    unique case (funct3_i)
      3'd0: result_o = alt_i ? a_i - b_i : a_i + b_i;
      3'd1: result_o = a_i << b_i[4:0];
      3'd2: result_o = {31'b0, lt};
      3'd3: result_o = {31'b0, ltu};
      3'd4: result_o = a_i ^ b_i;
      3'd5: result_o = alt_i ? $unsigned($signed(a_i) >>> b_i[4:0]) : a_i >> b_i[4:0];
      3'd6: result_o = a_i | b_i;
      3'd7: result_o = a_i & b_i;
    endcase
    if (mul_i) result_o = (funct3_i == 3'd0) ? prod[31:0] : prod[63:32];
  end

  always_comb begin
    unique case (funct3_i[2:1])
      2'b10:   taken_o = lt;
      2'b11:   taken_o = ltu;
      default: taken_o = eq;
    endcase
    taken_o ^= funct3_i[0];
  end

endmodule
