# FPGA-2 timing constraints: one 50 MHz board clock
create_clock -name clk -period 20.000 [get_ports clk]
derive_clock_uncertainty

# The reset button and the SPI wires from FPGA-1 are synchronized inside
# the design, and the outputs (I2S, LEDs) change far slower than the
# clock, so their pin timing is not checked here.
set_false_path -from [get_ports {rst_n spi_sclk spi_mosi spi_cs_n}]
set_false_path -to [get_ports *]