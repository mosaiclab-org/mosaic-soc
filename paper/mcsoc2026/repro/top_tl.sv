package syn_tl_types;
  typedef obi_pkg::obi_req_t obi_req_t;
  typedef obi_pkg::obi_resp_t obi_resp_t;
endpackage
// Rocket/BOOM geometry from rocket_sci.sv: TL_AW=32, TL_SZW=4, TL_SRCW=2, TL_SINKW=3
module top_tl import syn_tl_types::*; #(
  parameter int unsigned TL_AW=32, parameter int unsigned TL_SZW=4,
  parameter int unsigned TL_SRCW=2, parameter int unsigned TL_SINKW=3) (

    input  logic clk_i,
    input  logic rst_ni,

    // ── TileLink slave side (the tile's master port) ────────────────────
    // A channel (client -> us)
    input  logic                 tl_a_valid_i,
    output logic                 tl_a_ready_o,
    input  logic [2:0]           tl_a_opcode_i,
    input  logic [2:0]           tl_a_param_i,
    input  logic [TL_SZW-1:0]    tl_a_size_i,
    input  logic [TL_SRCW-1:0]   tl_a_source_i,
    input  logic [TL_AW-1:0]     tl_a_address_i,
    input  logic [7:0]           tl_a_mask_i,
    input  logic [63:0]          tl_a_data_i,
    input  logic                 tl_a_corrupt_i,
    // B channel (us -> client) — never probes, permanently idle
    output logic                 tl_b_valid_o,
    input  logic                 tl_b_ready_i,
    output logic [2:0]           tl_b_opcode_o,
    output logic [1:0]           tl_b_param_o,
    output logic [TL_SZW-1:0]    tl_b_size_o,
    output logic [TL_SRCW-1:0]   tl_b_source_o,
    output logic [TL_AW-1:0]     tl_b_address_o,
    // C channel (client -> us)
    input  logic                 tl_c_valid_i,
    output logic                 tl_c_ready_o,
    input  logic [2:0]           tl_c_opcode_i,
    input  logic [2:0]           tl_c_param_i,
    input  logic [TL_SZW-1:0]    tl_c_size_i,
    input  logic [TL_SRCW-1:0]   tl_c_source_i,
    input  logic [TL_AW-1:0]     tl_c_address_i,
    input  logic [63:0]          tl_c_data_i,
    input  logic                 tl_c_corrupt_i,
    // D channel (us -> client)
    output logic                 tl_d_valid_o,
    input  logic                 tl_d_ready_i,
    output logic [2:0]           tl_d_opcode_o,
    output logic [1:0]           tl_d_param_o,
    output logic [TL_SZW-1:0]    tl_d_size_o,
    output logic [TL_SRCW-1:0]   tl_d_source_o,
    output logic [TL_SINKW-1:0]  tl_d_sink_o,
    output logic                 tl_d_denied_o,
    output logic [63:0]          tl_d_data_o,
    output logic                 tl_d_corrupt_o,
    // E channel (client -> us)
    input  logic                 tl_e_valid_i,
    output logic                 tl_e_ready_o,
    input  logic [TL_SINKW-1:0]  tl_e_sink_i,

    // ── OBI master side ─────────────────────────────────────────────────
    output obi_req_t  obi_req_o,
    input  obi_resp_t obi_resp_i
);
  mosaic_tilelink_to_obi #(.obi_req_t(obi_req_t), .obi_resp_t(obi_resp_t),
    .TL_AW(TL_AW), .TL_SZW(TL_SZW), .TL_SRCW(TL_SRCW), .TL_SINKW(TL_SINKW)) u_bridge (.*);
endmodule
