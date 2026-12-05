onerror {resume}
quietly WaveActivateNextPane {} 0
add wave -noupdate /tb_usb/clk
add wave -noupdate /tb_usb/n_rst
add wave -noupdate /tb_usb/testname
add wave -noupdate -divider {AHB}
add wave -noupdate /tb_usb/hsel
add wave -noupdate -radix hexadecimal /tb_usb/haddr
add wave -noupdate /tb_usb/htrans
add wave -noupdate /tb_usb/hsize
add wave -noupdate /tb_usb/hwrite
add wave -noupdate -radix hexadecimal /tb_usb/hwdata
add wave -noupdate -radix hexadecimal /tb_usb/hrdata
add wave -noupdate /tb_usb/hready
add wave -noupdate /tb_usb/hresp
add wave -noupdate -divider {USB bus}
add wave -noupdate /tb_usb/bus
add wave -noupdate /tb_usb/dp_in
add wave -noupdate /tb_usb/dm_in
add wave -noupdate /tb_usb/dp_out
add wave -noupdate /tb_usb/dm_out
add wave -noupdate /tb_usb/d_mode
add wave -noupdate /tb_usb/host_drv
add wave -noupdate -divider {RX}
add wave -noupdate /tb_usb/DUT/rx/state
add wave -noupdate -radix hexadecimal /tb_usb/DUT/rx_packet
add wave -noupdate /tb_usb/DUT/rx_data_ready
add wave -noupdate /tb_usb/DUT/rx_error
add wave -noupdate /tb_usb/DUT/flush
add wave -noupdate /tb_usb/DUT/store_rx_packet_data
add wave -noupdate -divider {Buffer}
add wave -noupdate -radix unsigned /tb_usb/DUT/buffer_occupancy
add wave -noupdate -divider {TX}
add wave -noupdate /tb_usb/DUT/tx/tx_state
add wave -noupdate -radix hexadecimal /tb_usb/DUT/tx_packet
add wave -noupdate /tb_usb/DUT/tx_transfer_active
add wave -noupdate /tb_usb/DUT/get_tx_packet_data
TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 200
configure wave -valuecolwidth 100
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
