# FPGA-1 timing constraints: one 50 MHz board clock
create_clock -name clk -period 20.000 [get_ports clk]
derive_clock_uncertainty

# The reset button and mic data are synchronized inside the design,
# and the outputs (I2S, SPI, LEDs) change far slower than the clock,
# so their pin timing is not checked here.
set_false_path -from [get_ports {rst_n mic_sd}]
set_false_path -to [get_ports *]
