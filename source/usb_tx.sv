`timescale 1ns / 10ps
// USB TX - Team 4 CDL
// 12 Mb/s transmitter at 100 MHz. Sends DATA0/DATA1 (with the buffer contents)
// and ACK/NAK/STALL. Dummy CRC16, no bit stuffing.
// tx_packet is a 1-clock PID pulse from the AHB (0 = no request).
// Bad PID or DATA with an empty buffer -> tx_error pulse, nothing sent.
// EOP = SE0, SE0, J, then J for one more bit before tx_transfer_active drops.

module usb_tx #(
    parameter logic [15:0] CRC16 = 16'hBEEF       // fixed data CRC (no CRC bonus), sent LSB first
) (
    input  logic       clk,
    input  logic       n_rst,

    // AHB subordinate -> TX
    input  logic [3:0] tx_packet,                 // one-clock PID pulse (0 = no request)
    output logic       tx_transfer_active,        // high from request to end of EOP (drives d_mode)
    output logic       tx_error,                  // one-clock pulse: request rejected

    // data buffer <-> TX
    input  logic [7:0] tx_packet_data,            // head byte of the buffer
    input  logic [6:0] buffer_occupancy,
    output logic       get_tx_packet_data,        // one-clock pulse: byte taken

    // USB line
    output logic       dp_out,
    output logic       dm_out
);

    // ------------------------------------------------------------------------
    // Constants
    // ------------------------------------------------------------------------
    // PIDs (team agreement: 4-bit PIDs on rx_packet / tx_packet)
    localparam logic [3:0] PID_DATA0 = 4'b0011;
    localparam logic [3:0] PID_DATA1 = 4'b1011;
    localparam logic [3:0] PID_ACK   = 4'b0010;
    localparam logic [3:0] PID_NAK   = 4'b1010;
    localparam logic [3:0] PID_STALL = 4'b1110;

    localparam logic [7:0] SYNC_BYTE = 8'h80;     // KJKJKJKK, sent LSB first

    typedef enum logic [3:0] {
        IDLE     = 4'd0,
        SYNC     = 4'd1,
        PID      = 4'd2,
        DATA     = 4'd3,
        CRC_LO   = 4'd4,
        CRC_HI   = 4'd5,
        EOP_SE0A = 4'd6,
        EOP_SE0B = 4'd7,
        EOP_J    = 4'd8,
        EOP_IDLE = 4'd9
    } state_t;

    // ------------------------------------------------------------------------
    // Signals
    // ------------------------------------------------------------------------
    state_t     state, next_state;
    logic [3:0] pid_reg, pid_next;
    logic [7:0] shift, shift_next;
    logic [2:0] bit_count, bit_next;
    logic [4:0] phase, phase_next, phase_sum;
    logic       bit_tick;
    logic       dp_next, dm_next;
    logic       tx_error_next;

    logic       req, req_valid, req_data, req_ok;
    logic       pid_is_data;
    logic       byte_done;
    logic       more_data;

    // ========================================================================
    // REQUEST DECODE
    // ========================================================================
    always_comb begin : request_decode
        req       = (state == IDLE) && (tx_packet != 4'd0);
        req_data  = (tx_packet == PID_DATA0) || (tx_packet == PID_DATA1);
        req_valid = req_data || (tx_packet == PID_ACK) || (tx_packet == PID_NAK) ||
                    (tx_packet == PID_STALL);
        req_ok    = req && req_valid && !(req_data && (buffer_occupancy == 7'd0));
        tx_error_next = req && !req_ok;

        pid_is_data = (pid_reg == PID_DATA0) || (pid_reg == PID_DATA1);
        more_data   = (buffer_occupancy != 7'd0);
    end

    // ========================================================================
    // BIT TIMING  (+3 per clock, wrap at 25: one tick per 8.33 clocks)
    // ========================================================================
    always_comb begin : bit_timing
        phase_sum = phase + 5'd3;
        bit_tick  = (state != IDLE) && (phase_sum >= 5'd25);
        if (state == IDLE)
            phase_next = 5'd0;                    // first bit is a full bit time after the request
        else if (bit_tick)
            phase_next = phase_sum - 5'd25;
        else
            phase_next = phase_sum;
    end

    // ========================================================================
    // NEXT STATE / SERIALIZER / NRZI ENCODER
    // One bit goes on the line at every bit tick.
    // ========================================================================
    always_comb begin : next_state_logic
        next_state         = state;
        pid_next           = pid_reg;
        shift_next         = shift;
        bit_next           = bit_count;
        dp_next            = dp_out;
        dm_next            = dm_out;
        get_tx_packet_data = 1'b0;
        byte_done          = (bit_count == 3'd7);

        case (state)
            IDLE: begin
                dp_next = 1'b1;                   // hold J
                dm_next = 1'b0;
                if (req_ok) begin
                    next_state = SYNC;
                    pid_next   = tx_packet;
                    shift_next = SYNC_BYTE;
                    bit_next   = 3'd0;
                end
            end

            SYNC, PID, DATA, CRC_LO, CRC_HI: begin
                if (bit_tick) begin
                    // NRZI: 0 toggles, 1 holds
                    if (!shift[0]) begin
                        dp_next = ~dp_out;
                        dm_next = ~dm_out;
                    end
                    shift_next = {1'b0, shift[7:1]};
                    bit_next   = bit_count + 3'd1;

                    if (byte_done) begin          // last bit of this byte: load the next one
                        case (state)
                            SYNC: begin
                                next_state = PID;
                                shift_next = {~pid_reg, pid_reg};
                            end
                            PID, DATA: begin
                                if (!pid_is_data) begin
                                    next_state = EOP_SE0A;          // handshake: no data field
                                end else if (more_data) begin
                                    next_state         = DATA;
                                    shift_next         = tx_packet_data;
                                    get_tx_packet_data = 1'b1;
                                end else begin
                                    next_state = CRC_LO;
                                    shift_next = CRC16[7:0];
                                end
                            end
                            CRC_LO: begin
                                next_state = CRC_HI;
                                shift_next = CRC16[15:8];
                            end
                            default: begin                          // CRC_HI
                                next_state = EOP_SE0A;
                            end
                        endcase
                    end
                end
            end

            EOP_SE0A: if (bit_tick) begin
                dp_next = 1'b0; dm_next = 1'b0;   // SE0, bit 1
                next_state = EOP_SE0B;
            end

            EOP_SE0B: if (bit_tick) begin
                dp_next = 1'b0; dm_next = 1'b0;   // SE0, bit 2
                next_state = EOP_J;
            end

            EOP_J: if (bit_tick) begin
                dp_next = 1'b1; dm_next = 1'b0;   // J
                next_state = EOP_IDLE;
            end

            EOP_IDLE: if (bit_tick) begin         // J held for one bit time
                next_state = IDLE;
            end

            default: next_state = IDLE;
        endcase
    end

    // ========================================================================
    // REGISTERS
    // ========================================================================
    always_ff @(posedge clk, negedge n_rst) begin : registers
        if (!n_rst) begin
            state     <= IDLE;
            pid_reg   <= 4'd0;
            shift     <= 8'd0;
            bit_count <= 3'd0;
            phase     <= 5'd0;
            dp_out    <= 1'b1;                    // idle J
            dm_out    <= 1'b0;
            tx_error  <= 1'b0;
        end else begin
            state     <= next_state;
            pid_reg   <= pid_next;
            shift     <= shift_next;
            bit_count <= bit_next;
            phase     <= phase_next;
            dp_out    <= dp_next;
            dm_out    <= dm_next;
            tx_error  <= tx_error_next;
        end
    end

    // ========================================================================
    // OUTPUTS
    // ========================================================================
    always_comb begin : outputs
        tx_transfer_active = (state != IDLE);
    end

endmodule
