# Runs every test of the audio part, one after another.
# In the ModelSim Transcript (keep the braces, the folder name has spaces):
#     cd {C:/fpga/RealTimeAudio&VideoStreaming FPGA/sim}
#     do run_all.do
# Each test ends with one PASS or FAIL line. tb_audio_link simulates 0.3 s
# of audio over the Ethernet link and takes the longest (a few minutes each).

if {[file exists work]} { vdel -lib work -all }
vlib work

# Audio RTL, the video team's link modules (unchanged, for tb_audio_link)
# and the testbenches
eval vlog -quiet [glob ../rtl/*/*.v]
eval vlog -quiet +define+SIMULATION +incdir+video_link [glob video_link/*.v]
eval vlog -quiet +incdir+video_link [glob tb_*.v]

set unit_tests [list tb_sync_fifo tb_i2s_clkgen tb_i2s_rx tb_i2s_tx tb_playback \
                     tb_mic_test tb_dac_test tb_audio_pkt_source tb_audio_pkt_sink \
                     tb_audio_loop]; list

foreach tb $unit_tests {
    echo "==================== $tb ===================="
    vsim -quiet -onfinish stop work.$tb
    run -all
    quit -sim
}

foreach s {0 1} {
    echo "==================== tb_audio_link, scenario $s ===================="
    vsim -quiet -onfinish stop -gSCENARIO=$s work.tb_audio_link
    run -all
    quit -sim
}

echo "All tests finished. Search the transcript for FAIL or ERROR."
