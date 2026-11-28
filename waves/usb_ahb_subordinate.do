onerror {resume}
quietly WaveActivateNextPane {} 0
add wave -noupdate /tb_usb_ahb_subordinate/clk
add wave -noupdate /tb_usb_ahb_subordinate/n_rst
add wave -noupdate /tb_usb_ahb_subordinate/testname
add wave -noupdate -divider {AHB bus}
add wave -noupdate /tb_usb_ahb_subordinate/hsel
add wave -noupdate /tb_usb_ahb_subordinate/haddr
add wave -noupdate /tb_usb_ahb_subordinate/hsize
add wave -noupdate /tb_usb_ahb_subordinate/htrans
add wave -noupdate /tb_usb_ahb_subordinate/hwrite
add wave -noupdate /tb_usb_ahb_subordinate/hwdata
add wave -noupdate /tb_usb_ahb_subordinate/hrdata
add wave -noupdate /tb_usb_ahb_subordinate/hresp
add wave -noupdate /tb_usb_ahb_subordinate/hready
add wave -noupdate -divider USB
add wave -noupdate /tb_usb_ahb_subordinate/d_mode
add wave -noupdate /tb_usb_ahb_subordinate/RX_Packet
add wave -noupdate /tb_usb_ahb_subordinate/RX_Data_Ready
add wave -noupdate /tb_usb_ahb_subordinate/RX_Transfer_Active
add wave -noupdate /tb_usb_ahb_subordinate/RX_Error
add wave -noupdate /tb_usb_ahb_subordinate/Buffer_Occupancy
add wave -noupdate /tb_usb_ahb_subordinate/RX_Data
add wave -noupdate /tb_usb_ahb_subordinate/Get_RX_Data
add wave -noupdate /tb_usb_ahb_subordinate/Store_TX_Data
add wave -noupdate /tb_usb_ahb_subordinate/TX_Data
add wave -noupdate /tb_usb_ahb_subordinate/Clear
add wave -noupdate /tb_usb_ahb_subordinate/TX_Packet
add wave -noupdate /tb_usb_ahb_subordinate/TX_Transfer_Active
add wave -noupdate /tb_usb_ahb_subordinate/TX_Error
add wave -noupdate /tb_usb_ahb_subordinate/last_tx_pid
add wave -noupdate -divider {DUT internals}
add wave -noupdate /tb_usb_ahb_subordinate/DUT/tx_error
add wave -noupdate /tb_usb_ahb_subordinate/DUT/wr_d
add wave -noupdate /tb_usb_ahb_subordinate/DUT/rd_d
add wave -noupdate /tb_usb_ahb_subordinate/DUT/err_d
add wave -noupdate /tb_usb_ahb_subordinate/DUT/addr_d
add wave -noupdate /tb_usb_ahb_subordinate/DUT/state
add wave -noupdate /tb_usb_ahb_subordinate/DUT/cnt
add wave -noupdate /tb_usb_ahb_subordinate/DUT/tx_ctrl
add wave -noupdate /tb_usb_ahb_subordinate/DUT/status
add wave -noupdate /tb_usb_ahb_subordinate/DUT/tx_err
add wave -noupdate /tb_usb_ahb_subordinate/DUT/rx_err
TreeUpdate [SetDefaultTree]
WaveRestoreCursors {{Cursor 1} {4459943 ps} 0}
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
configure wave -timelineunits ps
update
WaveRestoreZoom {0 ps} {4683 ns}
