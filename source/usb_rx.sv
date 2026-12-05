`timescale 1ns / 10ps
// ============================================================================
// USB RX  (ECE 33700 CDL, Team 4, designer: George Nicolau)
//
// Full-speed (12 Mb/s) USB 1.1 bulk-transfer receiver, 100 MHz clock.
// No bonuses: fixed dummy CRC5 / CRC16 values, no bit stuffing.
//
// Receives OUT / IN tokens addressed to DEV_ADDR / DEV_ENDP, DATA0 / DATA1
// packets that follow an accepted OUT token, and ACK handshakes that follow
// an accepted IN token. Everything else is ignored (wrong address, out of
// context) or reported as an error (malformed packet).
//
// Every block below is one block of the "USB Receiver" RTL page in
// docs/CDL-Group-4.drawio, in the same order and with the same names.
// 102 flip-flops: input synchronizers 6, sampling/EOP 7, previous line 2,
// byte assembly 11, packet state 4, packet fields 45, recovery 19, outputs 8.
// ============================================================================

module usb_rx #(
    parameter logic [6:0]  DEV_ADDR    = 7'h2D,      // this endpoint's device address
    parameter logic [3:0]  DEV_ENDP    = 4'd0,       // this endpoint's number
    parameter logic [4:0]  DUMMY_CRC5  = 5'b10101,   // fixed token CRC (no CRC bonus)
    parameter logic [15:0] DUMMY_CRC16 = 16'hBEEF    // fixed data CRC, sent LSB first (0xEF, 0xBE)
) (
    input  logic       clk,
    input  logic       n_rst,

    // USB line (top-level pins)
    input  logic       dp_in,
    input  logic       dm_in,
    input  logic       d_mode,                 // 1 while the endpoint drives the bus: ignore the line

    // RX -> AHB subordinate
    output logic [3:0] rx_packet,              // PID of the last accepted packet (holds)
    output logic       rx_data_ready,          // 1-clock pulse per accepted packet, after its EOP
    output logic       rx_transfer_active,     // high while an addressed packet is being received
    output logic       rx_error,               // 1-clock pulse per malformed packet

    // RX -> data buffer
    output logic       flush,                  // 1-clock pulse: clear the buffer
    output logic       store_rx_packet_data,   // 1 clock per payload byte
    output logic [7:0] rx_packet_data          // payload byte to store
);

    // ------------------------------------------------------------------------
    // Constants
    // ------------------------------------------------------------------------
    // line symbols {dp, dm}
    localparam logic [1:0] J   = 2'b10;
    localparam logic [1:0] K   = 2'b01;
    localparam logic [1:0] SE0 = 2'b00;
    localparam logic [1:0] SE1 = 2'b11;

    // PIDs (team agreement: 4-bit PIDs on rx_packet / tx_packet)
    localparam logic [3:0] PID_OUT   = 4'b0001;
    localparam logic [3:0] PID_IN    = 4'b1001;
    localparam logic [3:0] PID_ACK   = 4'b0010;
    localparam logic [3:0] PID_DATA0 = 4'b0011;
    localparam logic [3:0] PID_DATA1 = 4'b1011;

    // packet context: which token the last accepted packet was
    localparam logic [1:0] CTX_NONE = 2'd0;
    localparam logic [1:0] CTX_OUT  = 2'd1;
    localparam logic [1:0] CTX_IN   = 2'd2;

    localparam logic [16:0] DRAIN_MAX = 17'd100000;  // 100,000 clk = 1 ms timeout

    typedef enum logic [3:0] {
        IDLE      = 4'd0,
        SYNC      = 4'd1,
        PID       = 4'd2,
        TOKEN     = 4'd3,
        DATA      = 4'd4,
        WAIT_EOP  = 4'd5,
        CHECK     = 4'd6,
        COMMIT    = 4'd7,
        ERROR     = 4'd8,
        IGNORE    = 4'd9,
        DRAIN_EOP = 4'd10,
        WAIT_IDLE = 4'd11
    } state_t;

    // ------------------------------------------------------------------------
    // Signals
    // ------------------------------------------------------------------------
    // input synchronizers / line decode
    logic [1:0]  s1, s2, old;
    logic [1:0]  line;
    logic        edge_det;

    // sampling / EOP
    logic [4:0]  phase, phase_next, phase_sum;
    logic        sample_tick, valid_bit, se0_sample, se1_sample;
    logic [1:0]  se0_count, se0_next;

    // NRZI decode
    logic [1:0]  prev_line, prev_line_next;
    logic        decoded_bit;

    // byte assembly
    logic [7:0]  shift, shift_next, byte_data;
    logic [2:0]  bit_count, bit_next;
    logic        counting, byte_valid;

    // packet state
    state_t      state, next_state;

    // packet fields
    logic [3:0]  pid;
    logic [15:0] token, tail;
    logic [6:0]  body_count;
    logic [1:0]  pkt_ctx;

    // packet validation
    logic [3:0]  pid_nib;
    logic        nib_tok, nib_data, nib_ack, pid_ok;
    logic [15:0] token_full;
    logic        token_match_full, tok_match;
    logic        is_tok, is_data, is_ack;
    logic        addressed, receiving, packet_ok;

    // recovery
    logic        boundary_seen, boundary_next;
    logic        idle_ok, idle_next;
    logic [16:0] drain_count, drain_next;

    // output decode
    logic [3:0]  rx_packet_next;
    logic        rx_data_ready_next, rx_error_next, rx_active_next, flush_next;

    // ========================================================================
    // INPUT SYNCHRONIZERS (6 FF)
    // ========================================================================
    always_ff @(posedge clk, negedge n_rst) begin : input_synchronizers
        if (!n_rst) begin
            s1  <= J;
            s2  <= J;
            old <= J;
        end else begin
            s1  <= {dp_in, dm_in};
            s2  <= s1;
            old <= s2;
        end
    end

    // ========================================================================
    // LINE DECODE
    // ========================================================================
    always_comb begin : line_decode
        line     = s2;
        edge_det = (s2 != old);
    end

    // ========================================================================
    // SAMPLING / EOP CONTROL
    // +3 per clk, wrap at 25: one sample_tick every 8.33 clk (one bit time),
    // re-centred on every line edge.
    // ========================================================================
    always_comb begin : sampling_eop_control
        phase_sum = phase + 5'd3;
        if (edge_det)
            phase_next = 5'd0;
        else
            phase_next = (phase_sum >= 5'd25) ? (phase_sum - 5'd25) : phase_sum;

        sample_tick = !edge_det && (phase < 5'd10) && (phase_sum >= 5'd10);
        valid_bit   = sample_tick && ((line == J) || (line == K));
        se0_sample  = sample_tick && (line == SE0);
        se1_sample  = sample_tick && (line == SE1);

        if (state == IDLE)
            se0_next = 2'd0;
        else if (sample_tick) begin
            if (line == SE0) se0_next = (se0_count == 2'd3) ? 2'd3 : (se0_count + 2'd1);
            else             se0_next = 2'd0;
        end else
            se0_next = se0_count;
    end

    // ========================================================================
    // SAMPLING / EOP REGISTERS (7 FF)
    // ========================================================================
    always_ff @(posedge clk, negedge n_rst) begin : sampling_eop_registers
        if (!n_rst) begin
            phase     <= 5'd0;
            se0_count <= 2'd0;
        end else begin
            phase     <= phase_next;
            se0_count <= se0_next;
        end
    end

    // ========================================================================
    // NRZI DECODE  (no change = 1)
    // ========================================================================
    always_comb begin : nrzi_decode
        decoded_bit = (line == prev_line);

        if (state == IDLE)
            prev_line_next = J;
        else if (valid_bit)
            prev_line_next = line;
        else
            prev_line_next = prev_line;
    end

    // ========================================================================
    // PREVIOUS LINE (2 FF)
    // ========================================================================
    always_ff @(posedge clk, negedge n_rst) begin : previous_line
        if (!n_rst) prev_line <= J;
        else        prev_line <= prev_line_next;
    end

    // ========================================================================
    // BYTE ASSEMBLY CONTROL  (LSB first)
    // ========================================================================
    always_comb begin : byte_assembly_control
        counting   = (state == SYNC) || (state == PID) || (state == TOKEN) || (state == DATA);
        byte_data  = {decoded_bit, shift[7:1]};
        byte_valid = valid_bit && counting && (bit_count == 3'd7);

        if (state == IDLE) begin
            bit_next   = 3'd0;
            shift_next = 8'd0;
        end else if (valid_bit && counting) begin
            bit_next   = bit_count + 3'd1;
            shift_next = byte_data;
        end else begin
            bit_next   = bit_count;
            shift_next = shift;
        end
    end

    // ========================================================================
    // BYTE ASSEMBLY REGISTERS (11 FF)
    // ========================================================================
    always_ff @(posedge clk, negedge n_rst) begin : byte_assembly_registers
        if (!n_rst) begin
            shift     <= 8'd0;
            bit_count <= 3'd0;
        end else begin
            shift     <= shift_next;
            bit_count <= bit_next;
        end
    end

    // ========================================================================
    // PACKET STATE (4 FF)
    // ========================================================================
    always_ff @(posedge clk, negedge n_rst) begin : packet_state
        if (!n_rst) state <= IDLE;
        else        state <= next_state;
    end

    // ========================================================================
    // PACKET CONTROL / NEXT STATE
    // ========================================================================
    always_comb begin : packet_next_state
        next_state = state;                                   // otherwise hold

        case (state)
            IDLE: begin
                if (line == K) next_state = SYNC;
            end

            SYNC: begin
                if (se0_sample || se1_sample)
                    next_state = ERROR;
                else if (valid_bit && (bit_count == 3'd0) && decoded_bit)
                    next_state = IDLE;                        // first bit not a K: idle glitch
                else if (byte_valid)
                    next_state = (byte_data == 8'h80) ? PID : ERROR;
            end

            PID: begin
                if (se0_sample || se1_sample)
                    next_state = ERROR;
                else if (byte_valid) begin
                    if (!pid_ok)       next_state = ERROR;
                    else if (nib_tok)  next_state = TOKEN;
                    else if (nib_data) next_state = (pkt_ctx == CTX_OUT) ? DATA : IGNORE;
                    else               next_state = (pkt_ctx == CTX_IN) ? WAIT_EOP : IGNORE;   // nib_ack
                end
            end

            TOKEN: begin
                if (se0_sample || se1_sample)
                    next_state = ERROR;
                else if (byte_valid && (body_count == 7'd1))
                    next_state = token_match_full ? WAIT_EOP : IGNORE;
            end

            DATA: begin
                if (se1_sample)
                    next_state = ERROR;
                else if (se0_sample)
                    next_state = WAIT_EOP;
                else if (byte_valid && (body_count >= 7'd66))
                    next_state = ERROR;                       // more than 64 payload bytes + CRC16
            end

            WAIT_EOP: begin
                if (sample_tick) begin
                    if (line == SE0) begin
                        if (se0_count == 2'd2) next_state = ERROR;   // 3rd SE0 bit
                    end else if ((line == J) && (se0_count == 2'd2))
                        next_state = CHECK;                          // SE0, SE0, J
                    else
                        next_state = ERROR;                          // K, SE1, or J too early
                end
            end

            CHECK:     next_state = packet_ok ? COMMIT : ERROR;
            COMMIT:    next_state = WAIT_IDLE;
            ERROR:     next_state = DRAIN_EOP;
            IGNORE:    next_state = DRAIN_EOP;

            DRAIN_EOP: begin
                if (idle_ok && (boundary_seen || (drain_count == DRAIN_MAX)))
                    next_state = WAIT_IDLE;
            end

            WAIT_IDLE: begin
                if (idle_ok) next_state = IDLE;
            end

            default:   next_state = IDLE;
        endcase

        if (d_mode) next_state = IDLE;                        // priority over every transition
    end

    // ========================================================================
    // PACKET VALIDATION
    // ========================================================================
    always_comb begin : packet_validation
        // PID byte being received
        pid_nib  = byte_data[3:0];
        nib_tok  = (pid_nib == PID_OUT)   || (pid_nib == PID_IN);
        nib_data = (pid_nib == PID_DATA0) || (pid_nib == PID_DATA1);
        nib_ack  = (pid_nib == PID_ACK);
        pid_ok   = (byte_data[7:4] == ~byte_data[3:0]) && (nib_tok || nib_data || nib_ack);

        // token fields: ADDR [6:0], ENDP [10:7], CRC5 [15:11]
        token_full       = {byte_data, token[15:8]};
        token_match_full = (token_full[6:0] == DEV_ADDR) && (token_full[10:7] == DEV_ENDP);
        tok_match        = (token[6:0] == DEV_ADDR) && (token[10:7] == DEV_ENDP);

        // registered PID
        is_tok  = (pid == PID_OUT)   || (pid == PID_IN);
        is_data = (pid == PID_DATA0) || (pid == PID_DATA1);
        is_ack  = (pid == PID_ACK);

        addressed = (is_tok && tok_match &&
                        ((state == WAIT_EOP) || (state == CHECK) || (state == COMMIT)))
                 || (is_data && (pkt_ctx == CTX_OUT))
                 || (is_ack  && (pkt_ctx == CTX_IN));

        receiving = (state == SYNC) || (state == PID) || (state == TOKEN) ||
                    (state == DATA) || (state == WAIT_EOP) || (state == CHECK);

        packet_ok = 1'b0;
        if (bit_count == 3'd0) begin                          // whole bytes only
            if (is_tok)
                packet_ok = (body_count == 7'd2) && (token[15:11] == DUMMY_CRC5);
            else if (is_data)
                packet_ok = (body_count >= 7'd2) && (tail == DUMMY_CRC16);
            else if (is_ack)
                packet_ok = (body_count == 7'd0);
        end
    end

    // ========================================================================
    // PACKET FIELD REGISTERS (45 FF)
    // ========================================================================
    always_ff @(posedge clk, negedge n_rst) begin : packet_field_registers
        if (!n_rst) begin
            pid        <= 4'd0;
            token      <= 16'd0;
            tail       <= 16'd0;
            body_count <= 7'd0;
            pkt_ctx    <= CTX_NONE;
        end else begin
            case (state)
                SYNC: begin
                    pid        <= 4'd0;
                    token      <= 16'd0;
                    tail       <= 16'd0;
                    body_count <= 7'd0;
                end
                PID: begin
                    if (byte_valid && pid_ok) begin
                        pid <= byte_data[3:0];
                        if (nib_tok) pkt_ctx <= CTX_NONE;
                    end
                end
                TOKEN: begin
                    if (byte_valid) begin
                        token      <= token_full;
                        body_count <= body_count + 7'd1;
                    end
                end
                DATA: begin
                    if (byte_valid) begin
                        tail       <= {byte_data, tail[15:8]};
                        body_count <= (body_count == 7'd127) ? 7'd127 : (body_count + 7'd1);
                    end
                end
                COMMIT: begin
                    pkt_ctx <= is_tok ? ((pid == PID_OUT) ? CTX_OUT : CTX_IN) : CTX_NONE;
                end
                ERROR, IGNORE: begin
                    pkt_ctx <= CTX_NONE;
                end
                default: ;                                    // hold
            endcase
        end
    end

    // ========================================================================
    // ERROR / IDLE RECOVERY
    // ========================================================================
    always_comb begin : error_idle_recovery
        if ((state == IDLE) || (state == WAIT_IDLE))
            boundary_next = 1'b0;
        else if (se0_sample)
            boundary_next = 1'b1;                             // SE0 seen in this packet
        else
            boundary_next = boundary_seen;

        idle_next = sample_tick ? (line == J) : idle_ok;

        if (state == DRAIN_EOP)
            drain_next = (drain_count == DRAIN_MAX) ? DRAIN_MAX : (drain_count + 17'd1);
        else
            drain_next = 17'd0;
    end

    // ========================================================================
    // RECOVERY REGISTERS (19 FF)
    // ========================================================================
    always_ff @(posedge clk, negedge n_rst) begin : recovery_registers
        if (!n_rst) begin
            boundary_seen <= 1'b0;
            idle_ok       <= 1'b0;
            drain_count   <= 17'd0;
        end else begin
            boundary_seen <= boundary_next;
            idle_ok       <= idle_next;
            drain_count   <= drain_next;
        end
    end

    // ========================================================================
    // OUTPUT DECODE
    // ========================================================================
    always_comb begin : output_decode
        rx_data_ready_next = (state == COMMIT) && addressed;
        rx_packet_next     = rx_data_ready_next ? pid : rx_packet;
        rx_error_next      = (state == ERROR);
        rx_active_next     = receiving && addressed && !d_mode;
        flush_next         = ((state == PID) && byte_valid && pid_ok && nib_data && (pkt_ctx == CTX_OUT))
                          || ((state == ERROR) && is_data && (pkt_ctx == CTX_OUT));

        // byte n is pushed when byte n+2 arrives, so the 2 CRC bytes never enter the buffer
        store_rx_packet_data = (state == DATA) && byte_valid &&
                               (body_count >= 7'd2) && (body_count < 7'd66);
        rx_packet_data       = tail[7:0];
    end

    // ========================================================================
    // OUTPUT REGISTERS (8 FF)
    // ========================================================================
    always_ff @(posedge clk, negedge n_rst) begin : output_registers
        if (!n_rst) begin
            rx_packet          <= 4'd0;
            rx_data_ready      <= 1'b0;
            rx_error           <= 1'b0;
            rx_transfer_active <= 1'b0;
            flush              <= 1'b0;
        end else begin
            rx_packet          <= rx_packet_next;
            rx_data_ready      <= rx_data_ready_next;
            rx_error           <= rx_error_next;
            rx_transfer_active <= rx_active_next;
            flush              <= flush_next;
        end
    end

endmodule
