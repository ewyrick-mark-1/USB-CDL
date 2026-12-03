onerror {resume}
quietly WaveActivateNextPane {} 0
add wave -noupdate /tb_usb_tx/clk
add wave -noupdate /tb_usb_tx/n_rst
add wave -noupdate /tb_usb_tx/testname
add wave -noupdate -divider {AHB -> TX}
add wave -noupdate -radix hexadecimal /tb_usb_tx/tx_packet
add wave -noupdate /tb_usb_tx/tx_transfer_active
add wave -noupdate /tb_usb_tx/tx_error
add wave -noupdate -divider {Buffer}
add wave -noupdate -radix unsigned /tb_usb_tx/buffer_occupancy
add wave -noupdate -radix hexadecimal /tb_usb_tx/tx_packet_data
add wave -noupdate /tb_usb_tx/get_tx_packet_data
add wave -noupdate -divider {USB line}
add wave -noupdate /tb_usb_tx/dp_out
add wave -noupdate /tb_usb_tx/dm_out
add wave -noupdate -divider {DUT}
add wave -noupdate /tb_usb_tx/DUT/state
add wave -noupdate -radix hexadecimal /tb_usb_tx/DUT/pid_reg
add wave -noupdate -radix hexadecimal /tb_usb_tx/DUT/shift
add wave -noupdate -radix unsigned /tb_usb_tx/DUT/bit_count
add wave -noupdate -radix unsigned /tb_usb_tx/DUT/phase
add wave -noupdate /tb_usb_tx/DUT/bit_tick
TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 200
configure wave -valuecolwidth 100
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
