`timescale 1ns / 10ps

module usb_tx #(
    parameter logic [31:0] CLOCK_HZ = 32'd100_000_000,
    parameter logic [31:0] USB_BIT_RATE = 32'd12_000_000,
    parameter logic [15:0] CRC16 = 16'hBEEF,
    parameter logic BIT_STUFF = 1'b0  // RX does not remove stuffed bits, so stuffing is off by default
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

    localparam logic [3:0] DATA0 = 4'b0011;
    localparam logic [3:0] DATA1 = 4'b1011;
    localparam logic [3:0] ACK   = 4'b0010;
    localparam logic [3:0] NAK   = 4'b1010;
    localparam logic [3:0] STALL = 4'b1110;

    typedef enum logic [4:0] {
        IDLE,
        WAIT_BUFFER,
        LOAD_SYNC,
        SEND_SYNC,
        LOAD_PID,
        SEND_PID,
        REQUEST_DATA,
        WAIT_DATA,
        LOAD_DATA,
        SEND_DATA,
        LOAD_CRC_LO,
        SEND_CRC_LO,
        LOAD_CRC_HI,
        SEND_CRC_HI,
        SEND_EOP,
        TX_COMPLETE,
        TX_ERROR_ST
    } state_t;

    state_t tx_state, next_state;

    logic [3:0] pid_code;
    logic [7:0] pid_reg;

    logic pid_valid;
    logic handshake;
    logic packet_armed;

    logic [7:0] shift_reg;
    logic [7:0] shift_reg_next;

    logic [2:0] bit_count;
    logic [2:0] bit_count_next;

    logic [2:0] one_count;
    logic [2:0] one_count_next;

    logic [1:0] eop_count;
    logic [1:0] eop_count_next;

    logic [31:0] timing_accumulator;
    logic bit_tick;

    logic bit_count_enable;
    logic bit_count_clear;
    logic bit_count_done;

    logic serial_load;
    logic serial_shift;

    logic [7:0] serial_data;
    logic serial_bit;

    logic stuff_pending;
    logic stuff_bit;

    logic dp_next, dm_next;

    logic serial_bit_valid;
    logic eop_active;
  
    logic field_done;

    always_comb begin : pid_decoder
        pid_valid = 1'b1;
        handshake = 1'b0;

        case (tx_packet)
            DATA0, DATA1, ACK, NAK, STALL:
                pid_valid = 1'b1;
            default: begin
                pid_valid = 1'b0;
            end
        endcase

        // tx_packet is only a one clock pulse, so decode the packet type from the latched PID
        case (pid_code)
            ACK, NAK, STALL:
                handshake = 1'b1;
            default:
                handshake = 1'b0;
        endcase
    end

    assign pid_reg = {~pid_code, pid_code};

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
        end else if (bit_count_enable && bit_tick && !stuff_pending) begin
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
        end else if (serial_shift && bit_tick && !stuff_pending) begin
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

    assign stuff_pending = BIT_STUFF && (one_count == 3'd6);

    always_comb begin : bit_stuffing
        stuff_bit = 1'b0;
        if (stuff_pending && bit_tick && serial_bit_valid) begin
            stuff_bit = 1'b1;
        end
    end

    always_comb begin : nrzi_encoder
        dp_next = dp_out;
        dm_next = dm_out;
        one_count_next = one_count;

        if(eop_active) begin
            if (eop_count < 2) begin
                dp_next = 1'b0;
                dm_next = 1'b0;
            end else begin
                dp_next = 1'b1;
                dm_next = 1'b0;
            end
        end else if (stuff_bit) begin
            dp_next = ~dp_out;
            dm_next = ~dm_out;
            one_count_next = 3'b0;
        end else if (serial_bit_valid && bit_tick) begin
            if (serial_bit == 1'b0) begin
                dp_next = ~dp_out;
                dm_next = ~dm_out;
                one_count_next = 3'b0;
            end else begin
                dp_next = dp_out;
                dm_next = dm_out;
                one_count_next = one_count + 1'b1;
            end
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

    always_comb begin : crc
        serial_data = 8'b0;
        case (tx_state)
            LOAD_SYNC:
                serial_data = 8'h80;
            LOAD_PID:
                serial_data = pid_reg;
            LOAD_DATA:
                serial_data = tx_packet_data;
            LOAD_CRC_LO:
                serial_data = CRC16[7:0];
            LOAD_CRC_HI:
                serial_data = CRC16[15:8];
            default:
                serial_data = 8'b0;
        endcase
    end

    always_comb begin : serial_valid_control
        serial_bit_valid = 1'b0;
        case (tx_state)
            SEND_SYNC,
            SEND_PID,
            SEND_DATA,
            SEND_CRC_LO,
            SEND_CRC_HI: begin
                serial_bit_valid = 1'b1;
            end
            default: begin
                serial_bit_valid = 1'b0;
            end
        endcase
    end

    assign field_done = bit_tick && bit_count_done && !stuff_pending;
    assign eop_active = (tx_state == SEND_EOP);

    always_comb begin : eop_counter
        eop_count_next = eop_count;
        if (tx_state == LOAD_PID || tx_state == LOAD_CRC_HI) begin
            eop_count_next = 2'b0;
        end else if (eop_active && bit_tick) begin
            if (eop_count < 3)
                eop_count_next = eop_count + 1'b1;
            else
                eop_count_next = 2'b0;
        end
    end

    always_ff @(posedge clk or negedge n_rst) begin : eop_count_register
        if (!n_rst) begin
            eop_count <= 2'b0;
        end else begin
            eop_count <= eop_count_next;
        end
    end

    always_ff @(posedge clk, negedge n_rst) begin : fsm_state_register
        if (!n_rst) begin
            tx_state <= IDLE;
        end else begin
            tx_state <= next_state;
        end
    end

    always_ff @(posedge clk, negedge n_rst) begin : pid_register
        if (!n_rst) begin
            pid_code <= 4'b0;
            packet_armed <= 1'b1;
        end else begin
            if (!pid_valid)
                packet_armed <= 1'b1;

            if (tx_state == IDLE && pid_valid && packet_armed) begin
                pid_code <= tx_packet;
                packet_armed <= 1'b0;
            end
        end
    end

    assign tx_transfer_active = (tx_state != IDLE);
    // buffer is first-word fall-through: latch tx_packet_data in LOAD_DATA and pop it in the same clock
    assign get_tx_packet_data = (tx_state == LOAD_DATA);
    assign tx_error = (tx_state == TX_ERROR_ST);

    always_comb begin : main_fsm

        next_state = tx_state;

        serial_load = 1'b0;
        serial_shift = 1'b0;

        bit_count_enable = 1'b0;
        bit_count_clear = 1'b0;

        case (tx_state)
            IDLE: begin
                bit_count_clear = 1'b1;
                if (pid_valid && packet_armed)
                    next_state = WAIT_BUFFER;
                else
                    next_state = IDLE;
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
                serial_load = 1'b1;
                next_state = SEND_SYNC;
            end

            SEND_SYNC: begin
                serial_shift = 1'b1;
                bit_count_enable = 1'b1;
                if (field_done) begin
                    bit_count_clear = 1'b1;
                    next_state = LOAD_PID;
                end else begin
                    next_state = SEND_SYNC;
                end
            end

            LOAD_PID: begin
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
                next_state = WAIT_DATA;
            end
            
            WAIT_DATA: begin
                next_state = LOAD_DATA;
            end

            LOAD_DATA: begin
                serial_load = 1'b1;
                next_state = SEND_DATA;
            end

            SEND_DATA: begin
                serial_shift = 1'b1;
                bit_count_enable = 1'b1;

                if (field_done) begin
                    bit_count_clear = 1'b1;
                    if(buffer_occupancy == 0) begin
                        next_state = LOAD_CRC_LO;
                    end else begin
                        next_state = REQUEST_DATA;
                    end
                end
            end

            LOAD_CRC_LO: begin
                serial_load = 1'b1;
                next_state = SEND_CRC_LO;
            end

            SEND_CRC_LO: begin
                serial_shift = 1'b1;
                bit_count_enable = 1'b1;
                if (field_done) begin
                    bit_count_clear = 1'b1;
                    next_state = LOAD_CRC_HI;
                end else begin
                    next_state = SEND_CRC_LO;
                end
            end

            LOAD_CRC_HI: begin
                serial_load = 1'b1;
                next_state = SEND_CRC_HI;
            end

            SEND_CRC_HI: begin
                serial_shift = 1'b1;
                bit_count_enable = 1'b1;
                if (field_done) begin
                    bit_count_clear = 1'b1;
                    next_state = SEND_EOP;
                end else begin
                    next_state = SEND_CRC_HI;
                end
            end

            SEND_EOP: begin
                // SE0, SE0, then hold J for a full bit time before finishing
                if (bit_tick && eop_count == 2'd3) begin
                    next_state = TX_COMPLETE;
                end else begin
                    next_state = SEND_EOP;
                end
            end

            TX_COMPLETE:
                next_state = IDLE;

            TX_ERROR_ST:
                next_state = IDLE;

            default: begin
                next_state = IDLE;
            end
        endcase
    end

endmodule
