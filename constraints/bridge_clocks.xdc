create_clock -name ACLK -period 10.000 [get_ports ACLK]
create_clock -name link_clk -period 14.000 [get_ports link_clk]
set_clock_groups -asynchronous -group [get_clocks ACLK] -group [get_clocks link_clk]
