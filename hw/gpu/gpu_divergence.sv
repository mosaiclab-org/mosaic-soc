// Copyright 2026 MOSAIC-SoC contributors
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// gpu_divergence: one split/join stack per warp (IPDOM reconvergence), with
// Vortex's contract.
//
// SPLIT parts the active lanes by a condition. If both groups have lanes, the
// smaller one runs first, and the stack keeps the full mask and the address
// after the split. The split returns the stack level it found.
// JOIN gives that level back. If it equals the current level, the split did not
// part anything. Otherwise the first join of a level switches to the other
// group, at the kept address; the second restores the full mask and goes on.
//
// Every divergence takes at least one lane out of the group, so Lanes-1 levels
// are enough for any program whose splits and joins nest.

module gpu_divergence #(
    parameter int unsigned Warps = 2,
    parameter int unsigned Lanes = 2,
    localparam int unsigned WidW = (Warps > 1) ? $clog2(Warps) : 1,
    localparam int unsigned Depth = (Lanes > 1) ? Lanes - 1 : 1,
    localparam int unsigned PtrW = $clog2(Depth + 1)
) (
    input  logic             clk_i,
    input  logic             rst_ni,
    input  logic             clear_i,   // a kernel starts: every stack is empty
    input  logic [WidW-1:0]  wid_i,
    input  logic [Lanes-1:0] tmask_i,
    input  logic [31:0]      next_pc_i, // the address after this instruction

    input  logic             split_i,
    input  logic [Lanes-1:0] cond_i,
    input  logic             join_i,
    input  logic [31:0]      join_ptr_i,

    // Combinational, for the split or join presented now.
    output logic [31:0]      ptr_o,
    output logic [Lanes-1:0] tmask_o,
    output logic [31:0]      pc_o,
    output logic             error_o
);

  logic [PtrW-1:0]  ptr_q  [Warps];
  logic [Lanes-1:0] mask_q [Warps][Depth];
  logic [31:0]      pc_q   [Warps][Depth];
  logic             half_q [Warps][Depth];  // the first group has joined

  logic [Lanes-1:0] yes, no;
  logic             diverge, first_is_yes, pop;
  logic [PtrW-1:0]  ptr, top;

  assign yes          = tmask_i & cond_i;
  assign no           = tmask_i & ~cond_i;
  assign diverge      = (yes != '0) && (no != '0);
  assign first_is_yes = $countones(yes) <= $countones(no);
  assign ptr          = ptr_q[wid_i];
  assign top          = ptr - PtrW'(1);
  assign pop          = join_i && join_ptr_i != 32'(ptr);
  assign ptr_o        = 32'(ptr);

  // A join may only name the current level or the one just below it.
  assign error_o = (split_i && diverge && ptr == PtrW'(Depth)) ||
                   (pop && (ptr == '0 || join_ptr_i != 32'(top)));

  always_comb begin
    tmask_o = tmask_i;
    pc_o    = next_pc_i;
    if (split_i && diverge) begin
      tmask_o = first_is_yes ? yes : no;
    end else if (pop && !error_o) begin
      if (half_q[wid_i][top]) begin
        tmask_o = mask_q[wid_i][top];
      end else begin
        tmask_o = mask_q[wid_i][top] & ~tmask_i;
        pc_o    = pc_q[wid_i][top];
      end
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      for (int w = 0; w < Warps; w++) begin
        ptr_q[w] <= '0;
        for (int d = 0; d < Depth; d++) begin
          mask_q[w][d] <= '0;
          pc_q[w][d]   <= '0;
          half_q[w][d] <= 1'b0;
        end
      end
    end else if (clear_i) begin
      for (int w = 0; w < Warps; w++) ptr_q[w] <= '0;
    end else if (!error_o) begin
      if (split_i && diverge) begin
        ptr_q[wid_i]       <= ptr + PtrW'(1);
        mask_q[wid_i][ptr] <= tmask_i;
        pc_q[wid_i][ptr]   <= next_pc_i;
        half_q[wid_i][ptr] <= 1'b0;
      end else if (pop) begin
        half_q[wid_i][top] <= 1'b1;
        if (half_q[wid_i][top]) ptr_q[wid_i] <= top;
      end
    end
  end

endmodule
