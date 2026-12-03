`timescale 1ns / 10ps

module usb_tx #(
    parameter integer CLOCK_HZ = 100_000_000,
    parameter integer USB_BIT_RATE = 12_000_000,
    parameter CRC5 = 5'b10101,
    parameter CRC16 = 16'hBEEF
)(
    input logic clk, n_rst,
    input logic [7:0] tx_packet_data,
    input logic [3:0] tx_packet,
    input logic [6:0] buffer_occupancy,

    output logic get_tx_packet_data,
    output logic tx_transfer_active,
    output logic tx_error,
    output logic dp_out, dm_out
);

    localparam DATA0 = 4'b0011;
    localparam DATA1 = 4'b1011;
    localparam ACK   = 4'b0010;
    localparam NAK   = 4'b1010;
    localparam STALL = 4'b1110;

    typedef enum logic [3:0] {
        IDLE        = 4'b0000, 
        WAIT_BUFFER = 4'b0001,
        LOAD_SYNC   = 4'b0010,
        SEND_SYNC   = 4'b0011,
        LOAD_PID    = 4'b0100,
        SEND_PID    = 4'b0101,
        REQUEST_DATA = 4'b0110,
        LOAD_DATA   = 4'b0111,
        SEND_DATA   = 4'b1000,
        LOAD_CRC    = 4'b1001,
        SEND_CRC    = 4'b1010,
        SEND_EOP    = 4'b1011,
        TX_COMPLETE = 4'b1100,
        TX_ERROR_ST = 4'b1101
    } state_t;

    state_t tx_state;

    logic [7:0] pid_code;
    logic [7:0] shift_reg;
    logic [7:0] shift_reg_next;
    logic [2:0] bit_count;
    logic [15:0] crc_reg;

    logic [2:0] one_count;
    logic [2:0] one_count_next;

    logic bit_tick;
    logic bit_count_enable;
    logic bit_count_clear;
    logic bit_count_done;
    logic [2:0] bit_count_next;

    logic serial_load;
    logic serial_shift;

    logic [7:0] serial_data;
    logic serial_bit;

    logic dp_next, dm_next;

    logic stuff_pending;
    logic [1:0]eop_count;
    
    logic pid_valid;
    logic handshake;
    logic field_done;

    always_comb begin : pid_decoder
        pid_valid = 1'b1;
        handshake = 1'b0;

        case (tx_packet)
            DATA0, DATA1:
                handshake = 1'b0;
            ACK, NAK, STALL:
                handshake = 1'b1;
            default: begin
                pid_valid = 1'b0;
            end
        endcase
    end

    assign pid_code = {~tx_packet, tx_packet};

    always_comb begin : crc_placeholder
        crc_reg = CRC16;
    end

    logic [31:0] timing_accumulator;

    always_ff @(posedge clk or negedge n_rst) begin : bit_timing_generator

        if (!n_rst) begin
            timing_accumulator <= 32'd0;
            bit_tick <= 1'b0;
        end else begin
            bit_tick <= 1'b0;

            if (timing_accumulator >= (CLOCK_HZ - USB_BIT_RATE)) begin
                timing_accumulator <= timing_accumulator - (CLOCK_HZ - USB_BIT_RATE);
                bit_tick <= 1'b1;

            end else begin
                timing_accumulator <= timing_accumulator + USB_BIT_RATE;
            end
        end
    end

    always_comb begin : bit_counter
        if (bit_count_clear) begin
            bit_count_next = 3'd0;
        end else if (bit_count_enable) begin
            bit_count_next = bit_count + 1'b1;
        end else begin
            bit_count_next = bit_count;
        end
    end
    always_ff @(posedge clk or negedge n_rst) begin : bit_count_register
        if (!n_rst) begin
            bit_count <= 3'd0;
        end else begin
            bit_count <= bit_count_next;
        end
    end

    assign bit_count_done = (bit_count == 3'd7);

    always_comb begin : serializer
        if(serial_load) begin
            shift_reg_next = serial_data;
        end else if (serial_shift) begin
            shift_reg_next = {1'b0, shift_reg[7:1]};
        end else begin
            shift_reg_next = shift_reg;
        end
    end

    always_ff @(posedge clk or negedge n_rst) begin : serial_register
        if (!n_rst) begin
            shift_reg <= 8'b0;
        end else begin
            shift_reg <= shift_reg_next;
        end
    end

    assign serial_bit = shift_reg[0];

    always_comb begin : nrzi_encoder
        if (serial_bit == 1'b0) begin
            dp_next = ~dp_out;
            dm_next = ~dm_out;
            one_count_next = one_count;
        end else if (tx_state == SEND_EOP && bit_tick) begin
            dp_next = 1'b0;
            dm_next = 1'b0;
            one_count_next = one_count;
        end else if (stuff_pending) begin
            dp_next = ~dp_out;
            dm_next = ~dm_out;
            one_count_next = 3'b0;
        end else begin
            dp_next = dp_out;
            dm_next = dm_out;
            one_count_next = (serial_bit == 1'b1) ? one_count + 1'b1 : 3'b0;
        end
    end

    always_ff @(posedge clk or negedge n_rst) begin : nrzi_state_register
        if (!n_rst) begin
            dp_out <= 1'b1;
            dm_out <= 1'b0;
            one_count <= 3'b0;
        end else if(tx_state == IDLE) begin
            dp_out <= 1'b1;
            dm_out <= 1'b0;
            one_count <= 3'b0;
        end else if (bit_tick) begin
            dp_out <= dp_next;
            dm_out <= dm_next;
            one_count <= one_count_next;
        end
    end

    assign field_done = bit_tick && bit_count_done && (stuff_pending || !(serial_bit && one_count == 3'd5));

    always_ff @(posedge clk, negedge n_rst) begin : fsm_state_register
        if (!n_rst) begin
            tx_state <= IDLE;
        end else begin
            tx_state <= next_state;
        end
    end

    assign tx_transfer_active = (tx_state != IDLE);

    always_comb begin : main_fsm

        next_state = tx_state;

        case (tx_state)
            IDLE: begin
                if (pid_valid)
                    next_state = WAIT_BUFFER;
                else
                    next_state = TX_ERROR_ST;
            end

            WAIT_BUFFER: begin
                if (handshake) begin
                    next_state = LOAD_SYNC;
                end else if (buffer_occupancy != 0) begin
                    next_state = LOAD_SYNC;
                end else begin
                    next_state = TX_ERROR_ST;
                end
            end

            LOAD_SYNC: begin
                serial_data = 8'b00000001;
                serial_load = 1'b1;
                next_state = SEND_SYNC;
            end

            SEND_SYNC: begin
                serial_shift = 1'b1;
                bit_count_enable = 1'b1;
                if (field_done) begin
                    next_state = LOAD_PID;
                end else begin
                    next_state = SEND_SYNC;
                end
            end

            LOAD_PID: begin
                serial_data = pid_code;
                serial_load = 1'b1;
                next_state = SEND_PID;
            end

            SEND_PID: begin
                serial_shift = 1'b1;
                bit_count_enable = 1'b1;
                if (field_done) begin
                    if (handshake)
                        next_state = SEND_EOP;
                    else
                        next_state = REQUEST_DATA;
                end
            end
    
            REQUEST_DATA: begin
                get_tx_packet_data = 1'b1;
                next_state = LOAD_DATA;
            end
            LOAD_DATA: begin
                serial_data = tx_packet_data;
                serial_load = 1'b1;
                next_state = SEND_DATA;
            end

            SEND_DATA: begin
                if (field_done && buffer_occupancy == 7'b0) begin
                    next_state = SEND_CRC;
                end else if (field_done) begin
                    next_state = REQUEST_DATA;
                end else begin
                    next_state = SEND_DATA;
                end
            end

            LOAD_CRC: begin
                serial_data = crc_reg[15:0];
                serial_load = 1'b1;
                next_state = SEND_CRC;
            end

            SEND_CRC: begin
                if (field_done && bit_count_done)
                    next_state = SEND_EOP;
            end

            SEND_EOP: begin
                if (bit_tick && eop_count == 2'd1)
                    next_state = TX_COMPLETE;
            end

            TX_COMPLETE:
                next_state = IDLE;

            TX_ERROR_ST:
                tx_error = 1'b1;
                next_state = IDLE;

            default:
                next_state = IDLE;
        endcase
    end

endmodule

















































































    always_ff @(posedge clk, negedge n_rst) begin : fsm_outputs

        if (!n_rst) begin

            tx_state       <= IDLE;

            pid_reg        <= 8'b0;
            tx_data_reg    <= 8'b0;
            shift_reg   <= 8'b0;

            byte_count     <= 7'b0;
            bit_count      <= 3'b0;

            crc_reg        <= 16'hFFFF;

            one_count      <= 3'b0;

            nrzi_state     <= 1'b1;

            stuff_bit      <= 1'b0;

            eop_count      <= 1'b0;

            data_loaded    <= 1'b0;

            tx_error       <= 1'b0;

            dp_out         <= 1'b1;
            dm_out         <= 1'b0;

        end

        else begin

            case (tx_state)

                //======================================
                // IDLE
                //======================================

                IDLE: begin

                    tx_error    <= 1'b0;
                    data_loaded <= 1'b0;

                    byte_count  <= 7'b0;
                    bit_count   <= 3'b0;

                    one_count   <= 3'b0;

                    dp_out      <= 1'b1;
                    dm_out      <= 1'b0;

                    if (pid_valid) begin
                        tx_state <= LOAD_PID;
                    end
                end

                //======================================
                // LOAD PID
                //======================================

                LOAD_PID: begin

                    if (pid_valid) begin

                        pid_reg <= pid_constant;

                        tx_state <= WAIT_BUFFER;

                    end

                    else begin

                        tx_state <= TX_ERROR;

                    end

                end

                //======================================
                // WAIT FOR FIFO
                //======================================

                WAIT_BUFFER: begin

                    if (handshake) begin

                        tx_state <= SEND_SYNC;

                    end

                    else if (buffer_occupancy != 0) begin

                        byte_count <= buffer_occupancy;

                        crc_reg <= 16'hFFFF;

                        tx_state <= SEND_SYNC;

                    end

                    else begin

                        tx_state <= TX_ERROR;

                    end

                end

                //======================================
                // SEND SYNC
                //======================================

                SEND_SYNC: begin

                    if (bit_tick) begin

                        tx_shift_reg <= 8'b10000000;

                        bit_count <= 3'b0;

                        nrzi_state <= 1'b1;

                        one_count <= 3'b0;

                        tx_state <= SEND_PID;

                    end

                end

                //======================================
                // SEND PID
                //======================================

                SEND_PID: begin

                    if (bit_tick) begin

                        tx_shift_reg <= pid_reg;

                        bit_count <= 3'b0;

                        if (handshake)
                            tx_state <= SEND_EOP;
                        else
                            tx_state <= SEND_DATA;

                    end

                end

                //======================================
                // SEND DATA
                //======================================

                SEND_DATA: begin

                    if (bit_tick) begin

                        if (data_loaded == 1'b0) begin

                            if (tx_packet_data_valid) begin

                                tx_data_reg <= tx_packet_data;

                                tx_shift_reg <= tx_packet_data;

                                data_loaded <= 1'b1;

                                bit_count <= 3'b0;

                            end

                        end

                        else begin

                            tx_shift_reg <=
                                tx_shift_reg >> 1;

                            bit_count <= bit_count + 1'b1;

                            crc_reg <= CRC16_Update(
                                crc_reg,
                                tx_shift_reg[0]
                            );

                            if (bit_count == 3'd7) begin

                                data_loaded <= 1'b0;

                                if (byte_count == 1)
                                    tx_state <= SEND_CRC;

                            end

                        end

                    end

                end

                //======================================
                // SEND CRC16
                //======================================

                SEND_CRC: begin

                    if (bit_tick) begin

                        tx_shift_reg <= ~crc_reg[7:0];

                        bit_count <= bit_count + 1'b1;

                        if (bit_count == 3'd7) begin

                            tx_state <= SEND_EOP;

                        end

                    end

                end

                //======================================
                // SEND EOP
                //======================================

                SEND_EOP: begin

                    if (bit_tick) begin

                        dp_out <= 1'b0;
                        dm_out <= 1'b0;

                        if (eop_count == 1'b1) begin

                            dp_out <= 1'b1;
                            dm_out <= 1'b0;

                            tx_state <= TX_COMPLETE;

                        end

                        eop_count <= ~eop_count;

                    end

                end

                //======================================
                // TRANSMISSION COMPLETE
                //======================================

                TX_COMPLETE: begin

                    dp_out <= 1'b1;
                    dm_out <= 1'b0;

                    data_loaded <= 1'b0;

                    tx_state <= IDLE;

                end

                //======================================
                // ERROR
                //======================================

                TX_ERROR: begin

                    tx_error <= 1'b1;

                    dp_out <= 1'b1;
                    dm_out <= 1'b0;

                    data_loaded <= 1'b0;

                    tx_state <= IDLE;

                end

                //======================================
                // DEFAULT
                //======================================

                default: begin

                    tx_state <= IDLE;

                end

            endcase

        end

    end


endmodule
    
