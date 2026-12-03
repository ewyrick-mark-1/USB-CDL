`timescale 1ns / 10ps
// USB data buffer - Team 4 CDL
// One shared 64 byte FIFO. AHB and RX write into it, AHB and TX read from it.
// rx_data / tx_packet_data always show the head byte (0 when empty), and a
// get pulse removes it on the next edge, so readers take it in the same clock.
// clear (0xD) and flush (RX) empty it and win over a store or get.

module usb_data_buffer #(
    // no parameters
) (
    input  logic       clk,
    input  logic       n_rst,

    // AHB subordinate side
    input  logic       clear,                  // empty the buffer (register 0xD)
    input  logic       store_tx_data,          // push tx_data
    input  logic [7:0] tx_data,
    input  logic       get_rx_data,            // pop the head byte (shown on rx_data)
    output logic [7:0] rx_data,
    output logic [6:0] buffer_occupancy,       // 0 to 64

    // USB RX side
    input  logic       flush,                  // empty the buffer
    input  logic       store_rx_packet_data,   // push rx_packet_data
    input  logic [7:0] rx_packet_data,

    // USB TX side
    input  logic       get_tx_packet_data,     // pop the head byte (shown on tx_packet_data)
    output logic [7:0] tx_packet_data
);

    localparam int DEPTH = 64;

    // storage: 64 x 8 bits
    logic [7:0] mem [DEPTH];

    logic [5:0] wr_ptr, wr_ptr_next;
    logic [5:0] rd_ptr, rd_ptr_next;
    logic [6:0] count, count_next;

    logic       clear_buffer;
    logic       empty, full;
    logic       push, pop;
    logic [7:0] byte_in;
    logic [7:0] head;

    // ========================================================================
    // CONTROL
    // ========================================================================
    assign clear_buffer = clear | flush;
    assign empty        = (count == 7'd0);
    assign full         = (count == 7'(DEPTH));
    assign push         = !clear_buffer && !full  && (store_tx_data | store_rx_packet_data);
    assign pop          = !clear_buffer && !empty && (get_rx_data   | get_tx_packet_data);
    // RX and TX never store in the same clock (d_mode); RX wins if they do
    assign byte_in      = store_rx_packet_data ? rx_packet_data : tx_data;

    // ========================================================================
    // NEXT POINTERS AND COUNT
    // ========================================================================
    always_comb begin : next_state
        if (clear_buffer) begin
            wr_ptr_next = 6'd0;
            rd_ptr_next = 6'd0;
            count_next  = 7'd0;
        end else begin
            wr_ptr_next = push ? (wr_ptr + 6'd1) : wr_ptr;      // 6 bits wrap at 64
            rd_ptr_next = pop  ? (rd_ptr + 6'd1) : rd_ptr;
            count_next  = count + {6'd0, push} - {6'd0, pop};
        end
    end

    // ========================================================================
    // POINTER AND COUNT REGISTERS
    // ========================================================================
    always_ff @(posedge clk, negedge n_rst) begin : pointer_registers
        if (!n_rst) begin
            wr_ptr <= 6'd0;
            rd_ptr <= 6'd0;
            count  <= 7'd0;
        end else begin
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;
            count  <= count_next;
        end
    end

    // ========================================================================
    // PAYLOAD STORAGE
    // ========================================================================
    always_ff @(posedge clk, negedge n_rst) begin : payload_storage
        if (!n_rst) begin
            for (int i = 0; i < DEPTH; i++) mem[i] <= 8'h00;
        end else if (push) begin
            mem[wr_ptr] <= byte_in;
        end
    end

    // ========================================================================
    // OUTPUTS (first-word fall-through)
    // ========================================================================
    assign head             = empty ? 8'h00 : mem[rd_ptr];
    assign rx_data          = head;
    assign tx_packet_data   = head;
    assign buffer_occupancy = count;

endmodule
