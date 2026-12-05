onerror {resume}
quietly WaveActivateNextPane {} 0
add wave -noupdate /tb_usb_tx/CLK_PERIOD
add wave -noupdate /tb_usb_tx/TIMEOUT
add wave -noupdate /tb_usb_tx/PID_ACK
add wave -noupdate /tb_usb_tx/PID_NAK
add wave -noupdate /tb_usb_tx/PID_STALL
add wave -noupdate /tb_usb_tx/PID_DATA0
add wave -noupdate /tb_usb_tx/PID_DATA1
add wave -noupdate /tb_usb_tx/CRC16_VALUE
add wave -noupdate /tb_usb_tx/clk
add wave -noupdate /tb_usb_tx/n_rst
add wave -noupdate /tb_usb_tx/tx_packet
add wave -noupdate /tb_usb_tx/tx_packet_data
add wave -noupdate /tb_usb_tx/buffer_occupancy
add wave -noupdate /tb_usb_tx/dp_out
add wave -noupdate /tb_usb_tx/dm_out
add wave -noupdate /tb_usb_tx/get_tx_packet_data
add wave -noupdate /tb_usb_tx/tx_transfer_active
add wave -noupdate /tb_usb_tx/tx_error
add wave -noupdate /tb_usb_tx/testname
add wave -noupdate /tb_usb_tx/fifo_read_count
add wave -noupdate /tb_usb_tx/capture_enable
TreeUpdate [SetDefaultTree]
WaveRestoreCursors {{Cursor 1} {11427994 ps} 0}
quietly wave cursor active 1
configure wave -namecolwidth 150
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 0
configure wave -snapdistance 10
configure wave -datasetprefix 0
configure wave -rowmargin 4
configure wave -childrowmargin 2
configure wave -gridoffset 0
configure wave -gridperiod 1
configure wave -griddelta 40
configure wave -timeline 0
configure wave -timelineunits ps
update
WaveRestoreZoom {0 ps} {35432250 ps}
