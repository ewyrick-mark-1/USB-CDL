onerror {resume}
quietly WaveActivateNextPane {} 0
add wave -noupdate /tb_usb_rx/clk
add wave -noupdate /tb_usb_rx/n_rst
add wave -noupdate /tb_usb_rx/testname
add wave -noupdate -divider {USB line}
add wave -noupdate /tb_usb_rx/dp_in
add wave -noupdate /tb_usb_rx/dm_in
add wave -noupdate /tb_usb_rx/d_mode
add wave -noupdate -divider {RX -> AHB}
add wave -noupdate /tb_usb_rx/RX_Packet
add wave -noupdate /tb_usb_rx/RX_Data_Ready
add wave -noupdate /tb_usb_rx/RX_Transfer_Active
add wave -noupdate /tb_usb_rx/RX_Error
add wave -noupdate -divider {RX -> data buffer}
add wave -noupdate /tb_usb_rx/Flush
add wave -noupdate /tb_usb_rx/Store_RX_Packet_Data
add wave -noupdate -radix hexadecimal /tb_usb_rx/RX_Packet_Data
add wave -noupdate -divider {DUT: bit sampling}
add wave -noupdate /tb_usb_rx/DUT/line
add wave -noupdate /tb_usb_rx/DUT/edge_det
add wave -noupdate -radix unsigned /tb_usb_rx/DUT/phase
add wave -noupdate /tb_usb_rx/DUT/sample_tick
add wave -noupdate /tb_usb_rx/DUT/valid_bit
add wave -noupdate /tb_usb_rx/DUT/decoded_bit
add wave -noupdate -radix unsigned /tb_usb_rx/DUT/se0_count
add wave -noupdate -divider {DUT: bytes and packet}
add wave -noupdate -radix unsigned /tb_usb_rx/DUT/bit_count
add wave -noupdate -radix hexadecimal /tb_usb_rx/DUT/byte_data
add wave -noupdate /tb_usb_rx/DUT/byte_valid
add wave -noupdate /tb_usb_rx/DUT/state
add wave -noupdate /tb_usb_rx/DUT/pid
add wave -noupdate -radix hexadecimal /tb_usb_rx/DUT/token
add wave -noupdate -radix hexadecimal /tb_usb_rx/DUT/tail
add wave -noupdate -radix unsigned /tb_usb_rx/DUT/body_count
add wave -noupdate /tb_usb_rx/DUT/pkt_ctx
add wave -noupdate /tb_usb_rx/DUT/addressed
add wave -noupdate /tb_usb_rx/DUT/packet_ok
add wave -noupdate -divider {DUT: recovery}
add wave -noupdate /tb_usb_rx/DUT/boundary_seen
add wave -noupdate /tb_usb_rx/DUT/idle_ok
add wave -noupdate -radix unsigned /tb_usb_rx/DUT/drain_count
add wave -noupdate -divider {TB monitor}
add wave -noupdate /tb_usb_rx/active_window
add wave -noupdate -radix unsigned /tb_usb_rx/n_ready
add wave -noupdate -radix unsigned /tb_usb_rx/n_error
add wave -noupdate -radix unsigned /tb_usb_rx/n_store
add wave -noupdate -radix unsigned /tb_usb_rx/n_fails
TreeUpdate [SetDefaultTree]
WaveRestoreCursors {{OUT token} {54305000 ps} 0} {{DATA0 8 bytes} {70135000 ps} 0} {{Bad CRC} {427385000 ps} 0} {{Minimum gap} {2205605000 ps} 0}
quietly wave cursor active 1
configure wave -namecolwidth 150
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -snapdistance 10
configure wave -datasetprefix 0
configure wave -rowmargin 4
configure wave -childrowmargin 2
configure wave -gridoffset 0
configure wave -gridperiod 1
configure wave -griddelta 40
configure wave -timeline 0
configure wave -timelineunits ns
update
WaveRestoreZoom {2328045 ns} {2332045 ns}
