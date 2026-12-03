`timescale 1ns / 10ps

module usb_databuffer #(

)(
    input logic clk,
    input logic n_rst,

    input logic get_tx_packet_data,
    input logic clear,
    input logic flush,
    input logic [7:0] tx_data,
    input logic store_tx_data,
    input logic get_rx_data,
    input logic store_rx_packet_data,
    input logic [7:0] rx_packet_data,

    output logic [7:0] tx_packet_data,
    output logic [6:0] buffer_occupancy,
    output logic [7:0] rx_data
);

logic [7:0] byte_in;
logic [511:0] mem;
logic clear_buffer;
logic push,
logic pop,
logic [5:0] wr_ptr,
logic [5:0] rd_ptr,
logic [5:0] wr_ptr_next;
logic [5:0] rd_ptr_next;
logic [6:0] count;
logic [6:0] count_next;

always_comb begin : write_select
    if(store_rx_packet_data) begin
        byte_in = rx_packet_data;
    end else begin
        byte_in = tx_data;
    end
end

always_ff @(posedge clk, negedge n_rst) begin : payload_storage
    if(!n_rst) begin
        mem[*] <= 0;
    end else if(push) begin
        mem[wr_ptr] <= byte_in;
    end else begin:
        hold;
    end
end

always_comb begin : read_select
    head = mem[rd_ptr];
end

always_comb begin : flush_control
    clear_buffer = clear | flush;
end

always_comb begin : access_control
    push = !clear_buffer & !full & (store_tx_data | store_rx_packet_data);
    pop = !clear_buffer & !empty & (get_rx_data | get_tx_packet_data);
end

always_comb begin : write_pointer_next
    if(clear_buffer) begin
        wr_ptr_next = 0;
    end else if(push) begin
        wr_ptr_next = wr_ptr + 1;
    end else begin
        wr_ptr_next = wr_ptr;
    end
end

always_ff @(posedge clk, negedge n_rst) begin : write_pointer
    if(!n_rst) begin
        wr_ptr <= 0;
    end else begin
        wr_ptr <= wr_ptr_next;
    end
end

always_comb begin : read_pointer_next
    if(clear_buffer) begin
        rd_ptr_next = 0;
    end else if(pop) begin
        rd_ptr_next = rd_ptr + 1;
    end else begin
        rd_ptr_next = rd_ptr;
    end
end

always_ff @(posedge clk, negedge n_rst) begin : read_pointer
    if(!n_rst) begin
        rd_ptr <= 0;
    end else begin
        rd_ptr <= rd_ptr_next;
    end
end

always_comb begin : occupancy_next
    if(clear_buffer) begin
        count_next = 0;
    end else begin
        count_next = count + push - pop;
    end
end

always_ff @(posedge clk, negedge n_rst) begin : occupancy
    if(!n_rst) begin
        count <= 0;
    end else begin
        count <= count_next;
    end
end

always_comb begin : status_decode
    empty = (count == 0);
    full = (count == 64);
    buffer_occupancy = count;   
end

endmodule