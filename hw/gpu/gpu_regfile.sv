// Copyright 2026 MOSAIC-SoC contributors
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// gpu_regfile: 32 registers per lane per warp, two reads and one write.
//
// Reads take one cycle and hold until the next read, which is the timing of an
// SRAM macro: this module is the one to replace per process (latches, or
// two-port macros) without touching the core. Here it is flip-flops.
// The registers have no reset, as an SRAM has none; x0 reads as 0.

module gpu_regfile #(
    parameter int unsigned Warps = 2,
    parameter int unsigned Lanes = 2,
    localparam int unsigned WidW = (Warps > 1) ? $clog2(Warps) : 1
) (
    input  logic                    clk_i,
    input  logic                    re_i,
    input  logic [WidW-1:0]         rwid_i,
    input  logic [4:0]              rs1_i,
    input  logic [4:0]              rs2_i,
    output logic [Lanes-1:0][31:0]  rs1_data_o,
    output logic [Lanes-1:0][31:0]  rs2_data_o,
    input  logic [Lanes-1:0]        we_i,
    input  logic [WidW-1:0]         wwid_i,
    input  logic [4:0]              rd_i,
    input  logic [Lanes-1:0][31:0]  rd_data_i
);

  for (genvar l = 0; l < Lanes; l++) begin : gen_lane
    logic [31:0] mem[Warps*32];

    always_ff @(posedge clk_i) begin
      if (we_i[l]) mem[{wwid_i, rd_i}] <= rd_data_i[l];
      if (re_i) begin
        rs1_data_o[l] <= (rs1_i == '0) ? '0 : mem[{rwid_i, rs1_i}];
        rs2_data_o[l] <= (rs2_i == '0) ? '0 : mem[{rwid_i, rs2_i}];
      end
    end
  end

endmodule
