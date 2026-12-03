onerror {resume}
quietly WaveActivateNextPane {} 0
add wave -noupdate /tb_usb_data_buffer/clk
add wave -noupdate /tb_usb_data_buffer/n_rst
add wave -noupdate /tb_usb_data_buffer/testname
add wave -noupdate -divider {AHB side}
add wave -noupdate /tb_usb_data_buffer/store_tx_data
add wave -noupdate -radix hexadecimal /tb_usb_data_buffer/tx_data
add wave -noupdate /tb_usb_data_buffer/get_rx_data
add wave -noupdate -radix hexadecimal /tb_usb_data_buffer/rx_data
add wave -noupdate /tb_usb_data_buffer/clear
add wave -noupdate -radix unsigned /tb_usb_data_buffer/buffer_occupancy
add wave -noupdate -divider {RX side}
add wave -noupdate /tb_usb_data_buffer/store_rx_packet_data
add wave -noupdate -radix hexadecimal /tb_usb_data_buffer/rx_packet_data
add wave -noupdate /tb_usb_data_buffer/flush
add wave -noupdate -divider {TX side}
add wave -noupdate /tb_usb_data_buffer/get_tx_packet_data
add wave -noupdate -radix hexadecimal /tb_usb_data_buffer/tx_packet_data
add wave -noupdate -divider {DUT}
add wave -noupdate -radix unsigned /tb_usb_data_buffer/DUT/wr_ptr
add wave -noupdate -radix unsigned /tb_usb_data_buffer/DUT/rd_ptr
add wave -noupdate -radix unsigned /tb_usb_data_buffer/DUT/count
TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 200
configure wave -valuecolwidth 100
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
