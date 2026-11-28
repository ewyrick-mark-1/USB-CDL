`timescale 1ns / 10ps

module usb_ahb_subordinate #(
    // parameters
) (
    input  logic        clk,
    input  logic        n_rst,

    // AHB bus (from the SoC)
    input  logic        hsel,
    input  logic [3:0]  haddr,
    input  logic [1:0]  hsize,
    input  logic [1:0]  htrans,
    input  logic        hwrite,
    input  logic [31:0] hwdata,
    output logic [31:0] hrdata,
    output logic        hresp,
    output logic        hready,

    // USB line drive mode (top-level output)
    output logic        d_mode,

    // RX -> AHB
    input  logic [3:0]  RX_Packet,
    input  logic        RX_Data_Ready,
    input  logic        RX_Transfer_Active,
    input  logic        RX_Error,

    // data buffer <-> AHB
    input  logic [6:0]  Buffer_Occupancy,
    input  logic [7:0]  RX_Data,
    output logic        Get_RX_Data,
    output logic        Store_TX_Data,
    output logic [7:0]  TX_Data,
    output logic        Clear,

    // AHB <-> TX
    output logic [3:0]  TX_Packet,
    input  logic        TX_Transfer_Active,
    input  logic        TX_Error
);



endmodule
