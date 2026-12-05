`timescale 1ns / 10ps
    // TOP LEVEL
module usb #(
    // dummy CRCs (no CRC bonus) - shared so RX and TX always agree
    parameter logic [6:0]  DEV_ADDR = 7'h2D,
    parameter logic [4:0]  CRC5     = 5'b10101,
    parameter logic [15:0] CRC16    = 16'hBEEF
) (
    input  logic        clk,
    input  logic        n_rst,

    // AHB bus (from the SoC)
    input  logic        hsel,
    input  logic [3:0]  haddr,
    input  logic [1:0]  htrans,
    input  logic [1:0]  hsize,
    input  logic        hwrite,
    input  logic [31:0] hwdata,
    output logic [31:0] hrdata,
    output logic        hresp,
    output logic        hready,

    // USB line
    input  logic        dp_in,
    input  logic        dm_in,
    output logic        dp_out,
    output logic        dm_out,
    output logic        d_mode
);

    // RX -> AHB
    logic [3:0] rx_packet;
    logic       rx_data_ready;
    logic       rx_transfer_active;
    logic       rx_error;

    // RX -> data buffer
    logic       flush;
    logic       store_rx_packet_data;
    logic [7:0] rx_packet_data;

    // AHB <-> data buffer
    logic [6:0] buffer_occupancy;
    logic [7:0] rx_data;
    logic       get_rx_data;
    logic       store_tx_data;
    logic [7:0] tx_data;
    logic       clear;

    // AHB <-> TX
    logic [3:0] tx_packet;
    logic       tx_transfer_active;
    logic       tx_error;

    // data buffer <-> TX
    logic       get_tx_packet_data;
    logic [7:0] tx_packet_data;

    usb_ahb_subordinate ahb (
        .clk(clk),
        .n_rst(n_rst),
        .hsel(hsel),
        .haddr(haddr),
        .hsize(hsize),
        .htrans(htrans),
        .hwrite(hwrite),
        .hwdata(hwdata),
        .hrdata(hrdata),
        .hresp(hresp),
        .hready(hready),
        .d_mode(d_mode),
        .rx_packet(rx_packet),
        .rx_data_ready(rx_data_ready),
        .rx_transfer_active(rx_transfer_active),
        .rx_error(rx_error),
        .buffer_occupancy(buffer_occupancy),
        .rx_data(rx_data),
        .get_rx_data(get_rx_data),
        .store_tx_data(store_tx_data),
        .tx_data(tx_data),
        .clear(clear),
        .tx_packet(tx_packet),
        .tx_transfer_active(tx_transfer_active),
        .tx_error(tx_error)
    );

    usb_rx #(
        .DEV_ADDR(DEV_ADDR),
        .DUMMY_CRC5(CRC5),
        .DUMMY_CRC16(CRC16)
    ) rx (
        .clk(clk),
        .n_rst(n_rst),
        .dp_in(dp_in),
        .dm_in(dm_in),
        .d_mode(d_mode),     // ignore the line while we drive it
        .rx_packet(rx_packet),
        .rx_data_ready(rx_data_ready),
        .rx_transfer_active(rx_transfer_active),
        .rx_error(rx_error),
        .flush(flush),
        .store_rx_packet_data(store_rx_packet_data),
        .rx_packet_data(rx_packet_data)
    );

    usb_databuffer buffer (
        .clk(clk),
        .n_rst(n_rst),
        .get_tx_packet_data(get_tx_packet_data),
        .clear(clear),
        .flush(flush),
        .tx_data(tx_data),
        .store_tx_data(store_tx_data),
        .get_rx_data(get_rx_data),
        .store_rx_packet_data(store_rx_packet_data),
        .rx_packet_data(rx_packet_data),
        .tx_packet_data(tx_packet_data),
        .buffer_occupancy(buffer_occupancy),
        .rx_data(rx_data)
    );

    usb_tx #(
        .CRC5(CRC5),
        .CRC16(CRC16)
    ) tx (
        .clk(clk),
        .n_rst(n_rst),
        .tx_packet_data(tx_packet_data),
        .tx_packet(tx_packet),
        .buffer_occupancy(buffer_occupancy),
        .get_tx_packet_data(get_tx_packet_data),
        .tx_transfer_active(tx_transfer_active),
        .tx_error(tx_error),
        .dp_out(dp_out),
        .dm_out(dm_out)
    );

endmodule
