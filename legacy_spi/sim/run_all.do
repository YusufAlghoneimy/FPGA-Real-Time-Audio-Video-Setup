# Runs every test for the hardware kit, one after another.
# In the ModelSim Transcript:
#     cd <repo folder>/sim
#     do run_all.do
# Each test ends with one PASS or FAIL line. The three system scenarios
# simulate 0.5 s of audio each and take the longest.

if {[file exists work]} { vdel -lib work -all }
vlib work

eval vlog -quiet [glob ../rtl/*/*.v]
eval vlog -quiet [glob tb_*.v]

set unit_tests [list tb_crc32 tb_sync_fifo tb_i2s_clkgen tb_i2s_rx tb_i2s_tx \
                     tb_spi_master tb_spi_slave tb_spi_link tb_spi_pkt tb_playback \
                     tb_mic_test tb_dac_test]; list

foreach tb $unit_tests {
    echo "==================== $tb ===================="
    vsim -quiet -onfinish stop work.$tb
    run -all
    quit -sim
}

foreach s {0 1 2} {
    echo "==================== tb_system, scenario $s ===================="
    vsim -quiet -onfinish stop -gSCENARIO=$s work.tb_system
    run -all
    quit -sim
}

echo "All tests finished. Search the transcript for FAIL or ERROR."
