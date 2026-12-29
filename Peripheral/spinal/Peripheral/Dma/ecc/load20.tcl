primary_clocks = '''
create_clock -name CLK_clk -period 12.5 [get_ports clk]
'''
generated_clocks = ""
clock_groups = ""
io_constraints = '''
set_load -max 0.020 [all_outputs]
set_load -min 0.020 [all_outputs]
'''
timing_exceptions = ""
