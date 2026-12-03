// Simulation-only dispatch-latency monitor (paper measurement; not part of the design).
module tdu_mon #(parameter int unsigned N = 7) (
  input logic clk_i, rst_ni, push, pop,
  input logic [31:0] push_data, pop_data,
  input logic [N-1:0] wake, park, sleep
);
  int unsigned cyc;
  always_ff @(posedge clk_i or negedge rst_ni)
    if (!rst_ni) cyc <= 0;
    else begin
      cyc <= cyc + 1;
      if (push)  $display("[tdumon] %0d PUSH id=%04h hint=%0d", cyc, push_data[31:16], push_data[15:11]);
      if (pop)   $display("[tdumon] %0d POP  id=%04h hint=%0d", cyc, pop_data[31:16], pop_data[15:11]);
      if (|wake) $display("[tdumon] %0d WAKE %b sleep=%b", cyc, wake, sleep);
      if (|park) $display("[tdumon] %0d PARK %b", cyc, park);
    end
endmodule
bind tdu tdu_mon #(.N(NUM_HARTS)) u_tdu_mon (.clk_i(clk_i), .rst_ni(rst_ni), .push(push), .pop(pop),
  .push_data(push_data), .pop_data(pop_data), .wake(core_wake_o), .park(core_park_o), .sleep(core_sleep_i));
