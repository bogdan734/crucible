# A clock of 10 ns on the processor's clock port; its inputs and outputs given a fifth of it, as the flow's own examples do.
current_design eightbit_core
set clk_period 10.0
create_clock -name clock -period $clk_period [get_ports clock]
set_input_delay [expr $clk_period * 0.2] -clock clock [all_inputs -no_clocks]
set_output_delay [expr $clk_period * 0.2] -clock clock [all_outputs]
