# Board reference clock: 50 MHz
create_clock -name CLOCK_50 -period 20.000 [get_ports {CLOCK_50}]

# PLL generated clock
derive_pll_clocks

# External SPI clock: 30 MHz, 50% duty cycle
create_clock -name SPI_SCLK -period 33.33 \
    -waveform {0.000 16.665} [get_ports {GPIO0_D23}]

# Clock uncertainties
derive_clock_uncertainty

# CDC - FIFO ram datapath
set_false_path -from [get_registers {*|rx_fifo_inst|mem*}] -to   [get_registers {*|rx_fifo_inst|rd_data_reg*}]
set_false_path -from [get_registers {*|tx_fifo_inst|mem*}] -to   [get_registers {*|tx_fifo_inst|rd_data_reg*}]

# CDC - Gray pointer datapath
set_false_path -to [get_registers {*|fifo_async:*|synchronizer:sync_rd2wr|sync_reg[0][*]}]
set_false_path -to [get_registers {*|fifo_async:*|synchronizer:sync_wr2rd|sync_reg[0][*]}]

# Async reset
set_false_path -from {clk_rst_gen:clk_rst_gen_inst|rstn0} -to [get_keepers {*}]
set_false_path -from {top_integration:top_integration_inst|rst_n} -to [get_keepers {*}]

#False path from spi clk to main clk
set_false_path -from [get_clocks {SPI_SCLK}] -to [get_clocks {clk_rst_gen_inst|\label_not_on_simu_altera:pll_inst|altpll_component|auto_generated|pll1|clk[0]}]
set_false_path -from [get_clocks {clk_rst_gen_inst|\label_not_on_simu_altera:pll_inst|altpll_component|auto_generated|pll1|clk[0]}] -to [get_clocks {SPI_SCLK}]