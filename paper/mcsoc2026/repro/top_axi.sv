package syn_axi_types;
  localparam int unsigned UW = 32;
    typedef struct packed {
      logic [4-1:0]   id;
      logic [64-1:0] addr;
      axi_pkg::len_t                   len;
      axi_pkg::size_t                  size;
      axi_pkg::burst_t                 burst;
      logic                            lock;
      axi_pkg::cache_t                 cache;
      axi_pkg::prot_t                  prot;
      axi_pkg::qos_t                   qos;
      axi_pkg::region_t                region;
      logic [UW-1:0] user;
    } axi_ar_chan_t;
    typedef struct packed {
      logic [4-1:0]   id;
      logic [64-1:0] addr;
      axi_pkg::len_t                   len;
      axi_pkg::size_t                  size;
      axi_pkg::burst_t                 burst;
      logic                            lock;
      axi_pkg::cache_t                 cache;
      axi_pkg::prot_t                  prot;
      axi_pkg::qos_t                   qos;
      axi_pkg::region_t                region;
      axi_pkg::atop_t                  atop;
      logic [UW-1:0] user;
    } axi_aw_chan_t;
    typedef struct packed {
      logic [64-1:0]     data;
      logic [(64/8)-1:0] strb;
      logic                                last;
      logic [UW-1:0]     user;
    } axi_w_chan_t;
    typedef struct packed {
      logic [4-1:0]   id;
      axi_pkg::resp_t                  resp;
      logic [UW-1:0] user;
    } b_chan_t;
    typedef struct packed {
      logic [4-1:0]   id;
      logic [64-1:0] data;
      axi_pkg::resp_t                  resp;
      logic                            last;
      logic [UW-1:0] user;
    } r_chan_t;
    typedef struct packed {
      axi_aw_chan_t aw;
      logic         aw_valid;
      axi_w_chan_t  w;
      logic         w_valid;
      logic         b_ready;
      axi_ar_chan_t ar;
      logic         ar_valid;
      logic         r_ready;
    } noc_req_t;
    typedef struct packed {
      logic    aw_ready;
      logic    ar_ready;
      logic    w_ready;
      logic    b_valid;
      b_chan_t b;
      logic    r_valid;
      r_chan_t r;
    } noc_resp_t;
endpackage
// CVA6 AXI geometry from cv32a6_mosaic_config_pkg: Id 4, Addr 64, Data 64
module top_axi import syn_axi_types::*; (
  input logic clk_i, input logic rst_ni,
  input noc_req_t axi_req_i, output noc_resp_t axi_resp_o,
  output obi_pkg::obi_req_t obi_req_o, input obi_pkg::obi_resp_t obi_resp_i);
  mosaic_axi_burst_to_obi #(.obi_req_t(obi_pkg::obi_req_t), .obi_resp_t(obi_pkg::obi_resp_t),
    .axi_req_t(noc_req_t), .axi_resp_t(noc_resp_t), .AxiIdWidth(4)) u_bridge (.*);
endmodule
