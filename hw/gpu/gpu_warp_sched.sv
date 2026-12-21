// Copyright 2026 MOSAIC-SoC contributors
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// gpu_warp_sched: the state of each warp (address, lane mask, live, waiting at
// a barrier) and the round-robin choice of the next one to run.
//
// One instruction is in flight in the whole core: `pick_i` takes the offered
// warp, and `retire_i` writes its next address and mask back before the next
// pick. A warp whose mask becomes 0 has ended.

module gpu_warp_sched #(
    parameter int unsigned Warps = 2,
    parameter int unsigned Lanes = 2,
    parameter int unsigned Barriers = 4,
    localparam int unsigned WidW = (Warps > 1) ? $clog2(Warps) : 1,
    localparam int unsigned BarW = $clog2(Barriers)
) (
    input  logic             clk_i,
    input  logic             rst_ni,

    input  logic             start_i,     // warp 0, lane 0, at start_pc_i
    input  logic             kill_i,      // end every warp
    input  logic [31:0]      start_pc_i,

    output logic             ready_o,     // a warp can run
    output logic             stuck_o,     // warps live, all of them waiting
    output logic [WidW-1:0]  wid_o,
    output logic [31:0]      pc_o,
    output logic [Lanes-1:0] tmask_o,
    output logic [Warps-1:0] live_o,
    input  logic             pick_i,

    input  logic             retire_i,
    input  logic [WidW-1:0]  wid_i,
    input  logic [31:0]      pc_i,
    input  logic [Lanes-1:0] tmask_i,

    // With retire_i: start the warps in spawn_i, lane 0, at spawn_pc_i.
    input  logic [Warps-1:0] spawn_i,
    input  logic [31:0]      spawn_pc_i,

    // With retire_i: arrive at a barrier that opens at bar_count_i warps.
    input  logic             bar_i,
    input  logic [BarW-1:0]  bar_id_i,
    input  logic [31:0]      bar_count_i
);

  logic [Warps-1:0] live_q, runnable, waiting;
  logic [Warps-1:0] at_bar_q[Barriers];
  logic [31:0]      pc_q    [Warps];
  logic [Lanes-1:0] tmask_q [Warps];
  logic [WidW-1:0]  last_q;

  always_comb begin
    waiting = '0;
    for (int b = 0; b < Barriers; b++) waiting |= at_bar_q[b];
  end

  assign runnable = live_q & ~waiting;
  assign ready_o  = runnable != '0;
  assign stuck_o  = live_q != '0 && runnable == '0;
  assign live_o   = live_q;
  assign pc_o     = pc_q[wid_o];
  assign tmask_o  = tmask_q[wid_o];

  // The first runnable warp after the last one that ran.
  always_comb begin
    wid_o = last_q;
    for (int i = Warps; i >= 1; i--) begin
      if (runnable[WidW'((32'(last_q) + i) % Warps)]) wid_o = WidW'((32'(last_q) + i) % Warps);
    end
  end

  logic [Warps-1:0] arrived;
  assign arrived = at_bar_q[bar_id_i] | (Warps'(1) << wid_i);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      live_q <= '0;
      last_q <= '0;
      for (int b = 0; b < Barriers; b++) at_bar_q[b] <= '0;
      for (int w = 0; w < Warps; w++) begin
        pc_q[w]    <= '0;
        tmask_q[w] <= '0;
      end
    end else if (start_i || kill_i) begin
      live_q     <= start_i ? Warps'(1) : '0;
      last_q     <= '0;
      pc_q[0]    <= start_pc_i;
      tmask_q[0] <= Lanes'(1);
      for (int b = 0; b < Barriers; b++) at_bar_q[b] <= '0;
    end else begin
      if (pick_i) last_q <= wid_o;
      if (retire_i) begin
        pc_q[wid_i]    <= pc_i;
        tmask_q[wid_i] <= tmask_i;
        live_q[wid_i]  <= tmask_i != '0;
        for (int w = 0; w < Warps; w++) begin
          if (spawn_i[w]) begin
            live_q[w]  <= 1'b1;
            pc_q[w]    <= spawn_pc_i;
            tmask_q[w] <= Lanes'(1);
          end
        end
        if (bar_i) begin
          at_bar_q[bar_id_i] <= (32'($countones(arrived)) >= bar_count_i) ? '0 : arrived;
        end
      end
    end
  end

endmodule
