// tb_cache176.v — Mapper 176 (FK23C) con la caché de bancos (115.RBF: mapper_fk23c_cache.v + n8_os_iface.v).
//   - submapper 3 (Super Mario 160-in-1): $5xx5 = bits altos de la base PRG, modo 0 con máscara de 8 bits
//     (encendido: $C000/$E000 = bancos $FE/$FF), $5xx0 bit 7 y $5xx4/$5xx6 sin efecto en la base;
//   - la tabla (regs 145/146) lleva cada banco de 8 KiB al hueco de su página de 16 KiB;
//   - una ventana con su página fuera para al juego en la siguiente lectura de la ROM ($6C $FC $FF), página en $5FF9;
//   - lanzador en la RAM: la escritura de $5FF1 (registro del FK23C, fuera de $8000-$FFFF) seguida de un opcode en la
//     RAM apunta la vuelta a la RAM (c_ram5);
//   - submapper 0: la base como en mapper_fk23c.v ($5xx0 bit 3 = bit 7 de la base); RESET vuelve todo al encendido.
// Ejecutar: make -C hdl sim (se compila aparte, con -DN8_RBF_115).
`timescale 1ns/1ps

module tb_cache176;

`include "tb_bus.vh"

    task tabla(input [7:0] idx, input [7:0] val);
        begin os_reg(8'd145, idx); os_reg(8'd146, val); end
    endtask

    task ventana(input [2:0] i, input [7:0] want, input [8*64-1:0] msg);
        begin expect_read(16'h5FF8 + i, 8'hFF, want, msg); end
    endtask

    task parada(input [15:0] pc, input [8*64-1:0] msg);
        begin
            cpu_read(pc);
            check(last_cpu_d === 8'h6C, msg);
            cpu_read(pc + 1);
            check(last_cpu_d === 8'hFC, "parada: $FC");
            cpu_read(pc + 2);
            check(last_cpu_d === 8'hFF, "parada: $FF");
            check(dut.os_mode == 1, "parada: modo OS tras el JMP ($FFFC)");
        end
    endtask

    reg [3:0] sub;
    task arrancar;
        begin start_game12(12'd176, sub, 5'd31, 8'd0, 8'h80); end
    endtask

    initial begin
        $dumpfile("tb_cache176.vcd");
        $dumpvars(0, tb_cache176);
        repeat (4) cpu_read(16'h0000);
        sub = 4'd3;

        tabla(8'd0, 8'h80);                                 // página 0 (bancos 0-1) -> hueco 0
        tabla(8'd127, 8'h9F);                               // página 127 (bancos $FE-$FF) -> hueco 31

        arrancar;
        check(dut.os_mode == 0, "mapper 176 en el 115: modo juego");
        expect_prg(16'h8010, 19'h00010, "encendido: $8000 = banco 0 -> hueco 0");
        expect_prg(16'hA010, 19'h02010, "encendido: $A000 = banco 1");
        expect_prg(16'hC010, 19'h7C010, "encendido: $C000 = banco $FE -> hueco 31");
        expect_prg(16'hE010, 19'h7E010, "encendido: $E000 = banco $FF");
        check(last_cpu_d === 8'hzz, "encendido: sin parada");

        // $5FF5 = 1: A21. Todas las ventanas pasan a la segunda mitad (bancos $100, $101, $1FE, $1FF): fuera.
        cpu_write(16'h5FF5, 8'h01);
        parada(16'hE61B, "msb: el opcode siguiente es $6C");
        ventana(1, 8'h80, "msb: página $80 (la de $8000) en $5FF9");
        ventana(5, 8'h1B, "msb: vuelta a $E61B (bajo)");
        ventana(6, 8'hE6, "msb: vuelta a $E61B (alto, bit 15 = 1)");
        tabla(8'h80, 8'h82);                                // página $80 -> hueco 2
        tabla(8'hFF, 8'h9E);                                // página $FF -> hueco 30
        os_reg(8'd144, 8'd0);
        arrancar;
        cpu_read(16'h0000);
        expect_prg(16'h8010, 19'h08010, "msb: $8000 = banco $100 -> hueco 2");
        expect_prg(16'hE010, 19'h7A010, "msb: $E000 = banco $1FF -> hueco 30");
        check(dut.os_mode == 0, "msb: sin parada tras cargarlas");

        // Registros que no tocan la base en el submapper 3: $5xx0 bit 7, $5xx4 y $5xx6
        cpu_write(16'h5FF0, 8'h80);                         // modo 0 (bit 7 no es base aquí)
        cpu_write(16'h5FF4, 8'h55);
        cpu_write(16'h5FF6, 8'h0F);
        cpu_read(16'h0000);
        expect_prg(16'h8010, 19'h08010, "sub 3: $5xx0 bit 7, $5xx4 y $5xx6 no cambian la PRG");
        check(dut.os_mode == 0, "sub 3: sin parada");

        // Modo 1 (máscara $1F), base $78, msb 1: banco = (($80 | $78) << 1) & ~$1F | R6 = $1E0 | R6
        cpu_read(16'h0400);
        cpu_write(16'h5FF0, 8'h01);
        cpu_read(16'h0403);                                 // opcode en la RAM: falta apuntada
        check(dut.os.c_rm == 1, "RAM: la escritura de $5FF0 cuenta como de banco (c_ram5)");
        cpu_read(16'h0404); cpu_read(16'h0405);
        cpu_write(16'h5FF1, 8'h78);
        cpu_read(16'h0408);
        cpu_read(16'h8000);                                 // dato de una página que falta: $6C
        cpu_read(16'h0409);                                 // no era un opcode: se anula
        check(dut.os_mode == 0 && dut.os.vs_st == 0, "RAM: la lectura de datos no para");
        cpu_read(16'h0020); cpu_read(16'h0021);
        parada(16'h8000, "RAM: parada en el destino del JMP ($20)");
        ventana(5, 8'h03, "RAM: vuelta a $0403 (bajo)");
        ventana(6, 8'h04, "RAM: vuelta a $0403 (alto, bit 15 = 0)");
        tabla(8'hF0, 8'h83);                                // página $F0 (bancos $1E0-$1E1) -> hueco 3
        tabla(8'hFF, 8'h84);                                // (la $FF -> hueco 4)
        os_reg(8'd144, 8'd0);
        arrancar;
        cpu_read(16'h0403);
        cpu_write(16'h5FF1, 8'h78);
        cpu_read(16'h0408);
        check(dut.os.c_rm == 0, "RAM: con la página cargada no hay falta");
        expect_prg(16'h8010, 19'h0C010, "modo 1: $8000 = banco $1E0 -> hueco 3");
        expect_prg(16'hA010, 19'h0E010, "modo 1: $A000 = banco $1E1");
        expect_prg(16'hE010, 19'h12010, "modo 1: $E000 = banco $1FF -> hueco 4");
        check(dut.os_mode == 0, "modo 1: sin parada");

        // $5xx7 es $5xx3 (modo extendido) en el submapper 3; R8 = $C000 con la base sin máscara: $1F0 | 1
        cpu_write(16'h5FF7, 8'h02);
        cpu_write(16'h8000, 8'h08);
        cpu_write(16'h8001, 8'h01);
        parada(16'hE200, "ext: $C000 = banco $1F1 (página $F8) fuera");
        ventana(1, 8'hF8, "ext: página $F8 en $5FF9");
        tabla(8'hF8, 8'h87);
        os_reg(8'd144, 8'd0);
        arrancar;
        cpu_read(16'h0000);
        expect_prg(16'hC010, 19'h1E010, "ext: $C000 = banco $1F1 -> hueco 7");
        check(dut.os_mode == 0, "ext: sin parada");

        back_to_menu;
        ventana(0, 8'h00, "RESET: nada pendiente");
        arrancar;
        expect_prg(16'h8010, 19'h00010, "RESET: $8000 = banco 0");
        expect_prg(16'hE010, 19'h7E010, "RESET: $E000 = banco $FF (msb a cero)");
        check(dut.os_mode == 0, "RESET: sin parada");

        // Submapper 0: $5xx0 bit 3 = bit 7 de la base (banco << 1 = $100), máscara de 6 bits
        back_to_menu;
        sub = 4'd0;
        arrancar;
        cpu_write(16'h5010, 8'h08);
        parada(16'hE100, "sub 0: base $80: fuera");
        ventana(1, 8'h9F, "sub 0: página $9F (bancos $13E-$13F); la $80 ya estaba");
        tabla(8'h9F, 8'h86);                                // bancos $13E-$13F -> hueco 6
        os_reg(8'd144, 8'd0);
        arrancar;
        cpu_read(16'h0000);
        expect_prg(16'h8010, 19'h08010, "sub 0: $8000 = banco $100 -> hueco 2");
        expect_prg(16'hE010, 19'h1A010, "sub 0: $E000 = banco $13F -> hueco 6");
        check(dut.os_mode == 0, "sub 0: sin parada");

        if (errors == 0) $display("tb_cache176: TODO BIEN");
        else             $display("tb_cache176: %0d FALLOS", errors);
        $finish;
    end
endmodule
