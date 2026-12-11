# Video link modules (copy, for testing only)

These files are copied unchanged from the video repository,
https://github.com/eoD-141/Video-Stream-Transmission-Between-FPGAs-
at commit 244eb8a (11 Dec 2026). They are only used by `tb_audio_link.v`,
which sends audio through the real link: udp_ip_tx, mac_tx, mii_tx,
mii_rx, mac_rx and udp_ip_rx.

Do not edit them here. When the video side adds the audio port (see
`docs/INTERFACE.md`), copy the new versions in and run the tests again.
They need `+define+SIMULATION` and `+incdir+video_link` (run_all.do does this).
